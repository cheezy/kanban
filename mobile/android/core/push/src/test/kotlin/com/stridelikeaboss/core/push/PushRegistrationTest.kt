package com.stridelikeaboss.core.push

import com.stridelikeaboss.core.network.ApiClient
import com.stridelikeaboss.core.network.AppUpdateState
import com.stridelikeaboss.core.network.AppVersion
import com.stridelikeaboss.core.network.StrideApi
import java.io.File
import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.ExecutorCoroutineDispatcher
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.cancel
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.job
import kotlinx.coroutines.joinAll
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import mockwebserver3.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** The registration through the real API client, against a local server and a store on disk. */
class PushRegistrationTest {
    @get:Rule
    val folder = TemporaryFolder()

    private val server = MockWebServer()
    private val device = DeviceServer()
    private val session = FakeSession()
    private val tokens = FakePushTokens()
    private val access = FakeNotificationAccess()
    private val retries = AtomicInteger()
    private lateinit var io: ExecutorCoroutineDispatcher
    private lateinit var scope: CoroutineScope
    private lateinit var diskScope: CoroutineScope
    private lateinit var disk: FailingStore
    private lateinit var store: PushStore
    private lateinit var api: StrideApi
    private lateinit var push: DevicePushRegistration

    private val file: File get() = File(folder.root, "${PushStore.FOLDER}/${PushStore.FILE_NAME}")

    @Before
    fun start() {
        server.dispatcher = device
        server.start()
        io = Executors.newFixedThreadPool(4).asCoroutineDispatcher()
        scope = CoroutineScope(SupervisorJob() + io)
        diskScope = CoroutineScope(SupervisorJob() + io)
        disk = FailingStore(pushDataStore(file, diskScope))
        store = PushStore(disk)
        api = ApiClient.create(
            baseUrl = server.url("/").toString(),
            version = AppVersion.of("1.2.3", 42),
            tokens = session,
            update = AppUpdateState { url -> "link:$url" },
            cleanups = setOf(PushCleanup { push }),
            io = io
        )
        push = registration(PushEnvironment.SANDBOX)
    }

    @After
    fun stop() {
        scope.cancel()
        diskScope.cancel()
        io.close()
        server.close()
    }

    @Test
    fun `a changed token re-registers`() = runTest {
        push.register()
        tokens.token = "example-token-two"
        push.register()

        assertEquals(listOf(sandbox("example-token-one"), sandbox("example-token-two")), device.requests)
    }

    @Test
    fun `an unchanged token digest sends nothing on start`() = runTest {
        push.register()

        registration(PushEnvironment.SANDBOX).register()

        assertEquals(listOf(sandbox("example-token-one")), device.requests)
    }

    @Test
    fun `the same token in the other project is sent`() = runTest {
        push.register()

        registration(PushEnvironment.PRODUCTION).register()

        assertEquals(listOf(sandbox("example-token-one"), production("example-token-one")), device.requests)
    }

    @Test
    fun `debug sends sandbox and release sends production`() = runTest {
        registration(PushEnvironment.of(debug = true)).register()
        registration(PushEnvironment.of(debug = false)).register()

        assertEquals(listOf(sandbox("example-token-one"), production("example-token-one")), device.requests)
    }

    @Test
    fun `sign-out deletes the token and unregisters`() = runTest {
        push.register()

        push.unregister()
        push.forget()

        assertEquals(listOf(sandbox("example-token-one"), CLEARED), device.requests)
        assertEquals(1, tokens.deletes.get())
        assertNull(store.digest())
    }

    @Test
    fun `unregister sends an empty token before the revoke`() = runTest {
        push.unregister()
        api.signOutCurrentDevice()

        assertEquals(listOf(CLEARED, "DELETE /api/me/devices/current"), device.requests)
    }

    @Test
    fun `unregister leaves the Firebase token for the forget after the revoke`() = runTest {
        push.register()

        push.unregister()

        assertEquals(0, tokens.deletes.get())
        assertNull(store.digest())
    }

    @Test
    fun `an unregister then a forget deletes a token the app never recorded`() = runTest {
        push.unregister()
        push.forget()

        assertEquals(1, tokens.deletes.get())
    }

    @Test
    fun `a sign-out deletes the token when the disk took no note of it`() = runTest {
        disk.failWrite = true
        push.unregister()
        disk.failWrite = false

        push.forget()

        assertEquals(1, tokens.deletes.get())
    }

    @Test
    fun `a sign-out whose deletion ran asks for no second one`() = runTest {
        push.unregister()
        push.forget()
        settle()

        push.forget()

        assertEquals(1, tokens.deletes.get())
    }

    @Test
    fun `a failed unregister still forgets the token here`() = runTest {
        push.register()
        device.answer = { DeviceServer.status(500, """{"error":"Internal server error"}""") }

        push.unregister()
        push.forget()

        assertNull(store.digest())
        assertEquals(1, tokens.deletes.get())
    }

    @Test
    fun `an unregister offline still forgets the token here`() = runTest {
        push.register()
        server.close()

        push.unregister()
        push.forget()

        assertNull(store.digest())
        assertEquals(1, tokens.deletes.get())
    }

    @Test
    fun `missing Play services saves settings and registers later`() = runTest {
        tokens.token = null
        push.register()
        assertEquals(emptyList<String>(), device.requests)

        tokens.token = "example-token-one"
        push.register()

        assertEquals(listOf(sandbox("example-token-one")), device.requests)
    }

    @Test
    fun `a refused registration is sent again on the next start`() = runTest {
        device.answer = { DeviceServer.status(422, """{"errors":{"push_token":["is invalid"]}}""") }
        push.register()
        assertNull(store.digest())

        device.answer = { DeviceServer.ok() }
        push.register()

        assertEquals(2, device.requests.size)
        assertNotNull(store.digest())
    }

    @Test
    fun `a registration answered with no body is sent again on the next start`() = runTest {
        device.answer = { DeviceServer.status(200, "") }
        push.register()

        push.register()

        assertEquals(2, device.requests.size)
    }

    @Test
    fun `the token itself is never on disk`() = runTest {
        push.register()

        assertTrue(file.length() > 0)
        assertFalse(file.readBytes().decodeToString().contains("example-token-one"))
    }

    @Test
    fun `a forget while the token is on its way records nothing`() = runTest {
        val release = CountDownLatch(1)
        device.firstWaits = release
        val sending = launch(io) { push.register() }
        assertTrue(device.arrived())

        push.forget()
        release.countDown()
        sending.join()

        assertNull(store.digest())
    }

    @Test
    fun `a token found for the last session is not sent for the next`() = runTest {
        val found = CompletableDeferred<Unit>()
        tokens.beforeAnswer = { found.await() }
        val asking = launch(start = CoroutineStart.UNDISPATCHED) { push.register() }

        push.forget()
        found.complete(Unit)
        asking.join()

        assertEquals(emptyList<String>(), device.requests)
    }

    @Test
    fun `unregister waits for a send on its way and clears last`() = runTest {
        val release = CountDownLatch(1)
        device.firstWaits = release
        val sending = launch(io) { push.register() }
        assertTrue(device.arrived())

        val clearing = launch(start = CoroutineStart.UNDISPATCHED) { push.unregister() }
        release.countDown()
        joinAll(sending, clearing)

        assertEquals(listOf(sandbox("example-token-one"), CLEARED), device.requests)
        assertNull(store.digest())
    }

    @Test
    fun `a send that queued during the unregister is dropped`() = runTest {
        val release = CountDownLatch(1)
        device.firstWaits = release
        val clearing = launch(io) { push.unregister() }
        assertTrue(device.arrived())

        val queued = launch(start = CoroutineStart.UNDISPATCHED) { push.register() }
        assertEquals(1, tokens.asks.get())
        release.countDown()
        joinAll(clearing, queued)

        assertEquals(listOf(CLEARED), device.requests)
    }

    @Test
    fun `a refused refresh during a send forgets without waiting for it`() = runTest {
        push.register()
        tokens.token = "example-token-two"
        device.answer = { DeviceServer.status(401, """{"error":"unauthorized"}""") }

        // In a scope of its own: a forget that waits for the send never ends, and must fail here, not hang.
        val sent = scope.launch { push.register() }
        val ended = withContext(io) {
            withTimeoutOrNull(TimeUnit.SECONDS.toMillis(DeviceServer.WAIT_SECONDS)) {
                sent.join()
                true
            }
        }

        assertEquals(true, ended)
        assertNull(store.digest())
        assertEquals(1, tokens.deletes.get())
    }

    @Test
    fun `two asks at once send the token once`() = runTest {
        joinAll(launch(io) { push.register() }, launch(io) { push.register() })

        assertEquals(listOf(sandbox("example-token-one")), device.requests)
    }

    @Test
    fun `forget with no digest leaves the Firebase token`() = runTest {
        push.forget()

        assertEquals(0, tokens.deletes.get())
    }

    @Test
    fun `forget with a digest deletes the Firebase token`() = runTest {
        push.register()

        push.forget()

        assertEquals(1, tokens.deletes.get())
    }

    @Test
    fun `a deletion that failed is tried again at the next forget`() = runTest {
        tokens.deletion = {}
        push.register()
        push.forget()

        registration(PushEnvironment.SANDBOX).forget()

        assertEquals(2, tokens.deletes.get())
    }

    @Test
    fun `a deletion that was done is not tried again`() = runTest {
        push.register()
        push.forget()
        settle()

        push.forget()

        assertEquals(1, tokens.deletes.get())
    }

    @Test
    fun `a token whose registration got no good answer is deleted at the end`() = runTest {
        device.answer = { DeviceServer.status(500, """{"error":"Internal server error"}""") }
        push.register()

        push.forget()

        assertEquals(1, tokens.deletes.get())
    }

    @Test
    fun `a sign-out whose deletion failed is finished by the next forget`() = runTest {
        tokens.deletion = {}
        push.unregister()
        push.forget()

        push.forget()

        assertEquals(2, tokens.deletes.get())
    }

    @Test
    fun `a sign-out has its deletion tried again later`() = runTest {
        push.unregister()

        push.forget()

        assertEquals(1, retries.get())
    }

    @Test
    fun `a forget with nothing to delete asks for no later try`() = runTest {
        push.forget()

        assertEquals(0, retries.get())
    }

    @Test
    fun `a deletion that failed offline is finished later`() = runTest {
        tokens.deletion = {}
        push.unregister()
        push.forget()
        tokens.deletion = { done -> done() }

        assertTrue(registration(PushEnvironment.SANDBOX).finishForgetting { true })
        settle()

        assertEquals(2, tokens.deletes.get())
        assertFalse(store.forgetDigest())
    }

    @Test
    fun `a deletion that fails again is still to be finished`() = runTest {
        tokens.deletion = {}
        push.unregister()
        push.forget()

        assertFalse(push.finishForgetting { true })
        assertTrue(store.forgetDigest())
    }

    @Test
    fun `a deletion that was done leaves nothing to finish`() = runTest {
        push.unregister()
        push.forget()
        settle()

        assertTrue(push.finishForgetting { true })
        assertEquals(1, tokens.deletes.get())
    }

    @Test
    fun `a later try asks for no other, which Android gives it by itself`() = runTest {
        tokens.deletion = {}
        push.unregister()
        push.forget()

        push.finishForgetting { true }

        assertEquals(1, retries.get())
    }

    @Test
    fun `a sign-in while a deletion is finished has the token made after it`() = runTest {
        owedDeletion()
        lateinit var signIn: Job

        push.finishForgetting {
            // The answer was read before the sign-in was saved, and the sign-in registers before the deletion.
            signIn = launch(start = CoroutineStart.UNDISPATCHED) { push.register() }
            true
        }
        signIn.join()

        assertEquals(sandbox("example-token-two"), device.requests.last())
        assertNotNull(store.digest())
    }

    @Test
    fun `a sign-in before a deletion is finished keeps its token`() = runTest {
        owedDeletion()
        push.register()

        assertTrue(push.finishForgetting { false })
        settle()

        assertEquals(1, tokens.deletes.get())
        assertNotNull(store.digest())
    }

    @Test
    fun `a send on its way for a new sign-in is still recorded`() = runTest {
        owedDeletion()
        val release = CountDownLatch(1)
        device.firstWaits = release
        val sending = launch(io) { push.register() }
        assertTrue(device.arrived())

        push.finishForgetting { false }
        release.countDown()
        sending.join()

        assertNotNull(store.digest())
    }

    @Test
    fun `a session that cannot be read has its deletion finished the next time`() = runTest {
        owedDeletion()
        val refused = IOException("not now")

        val thrown = try {
            push.finishForgetting { throw refused }
            null
        } catch (e: IOException) {
            e
        }

        assertEquals(refused.message, thrown?.message)
        assertEquals(1, tokens.deletes.get())
        assertTrue(push.finishForgetting { true })
        assertEquals(2, tokens.deletes.get())
    }

    @Test
    fun `a sign-in after a session that could not be read registers`() = runTest {
        owedDeletion()
        try {
            push.finishForgetting { throw IOException("not now") }
        } catch (_: IOException) {
            // The job asks again later.
        }

        // In a scope of its own: a register that waits for good must fail here, not hang.
        val signIn = scope.launch { push.register() }
        val ended = withContext(io) {
            withTimeoutOrNull(TimeUnit.SECONDS.toMillis(DeviceServer.WAIT_SECONDS)) {
                signIn.join()
                true
            }
        }

        assertEquals(true, ended)
        assertNotNull(store.digest())
    }

    @Test
    fun `a deletion that ends after the next send leaves the new token to be deleted`() = runTest {
        var done = {}
        tokens.deletion = { done = it }
        push.register()
        push.forget()
        push.register()
        done()
        settle()

        push.forget()

        assertEquals(2, tokens.deletes.get())
    }

    @Test
    fun `the same token is sent again after a new sign-in`() = runTest {
        push.register()

        push.forget()
        push.register()

        assertEquals(listOf(sandbox("example-token-one"), sandbox("example-token-one")), device.requests)
    }

    @Test
    fun `a new token from Firebase is sent`() = runTest {
        push.onNewToken("example-token-new")
        settle()

        assertEquals(listOf(sandbox("example-token-new")), device.requests)
    }

    @Test
    fun `a new token while signed out sends nothing`() = runTest {
        session.pair = null

        push.onNewToken("example-token-new")
        settle()

        assertEquals(emptyList<String>(), device.requests)
        assertNull(store.digest())
    }

    @Test
    fun `a new token with notifications off sends nothing`() = runTest {
        access.on = false

        push.onNewToken("example-token-new")
        settle()

        assertEquals(emptyList<String>(), device.requests)
    }

    @Test
    fun `a new token after Not now sends nothing on Android 12`() = runTest {
        access.asksPermission = false
        store.record(NotifyAnswer.NOT_NOW)

        push.onNewToken("example-token-new")
        settle()

        assertEquals(emptyList<String>(), device.requests)
    }

    @Test
    fun `a start before the prompt is answered asks for no token on Android 12`() = runTest {
        access.asksPermission = false

        push.register()

        assertEquals(0, tokens.asks.get())
    }

    @Test
    fun `a start after Not now sends nothing on Android 12`() = runTest {
        access.asksPermission = false
        store.record(NotifyAnswer.NOT_NOW)

        push.register()

        assertEquals(emptyList<String>(), device.requests)
    }

    @Test
    fun `a start after Turn on sends the token on Android 12`() = runTest {
        access.asksPermission = false
        store.record(NotifyAnswer.TURNED_ON)

        push.register()

        assertEquals(listOf(sandbox("example-token-one")), device.requests)
    }

    @Test
    fun `an answer that cannot be read sends nothing on Android 12`() = runTest {
        access.asksPermission = false
        store.record(NotifyAnswer.TURNED_ON)
        disk.failRead = true

        push.register()

        assertEquals(emptyList<String>(), device.requests)
    }

    @Test
    fun `a start with notifications off in Android settings asks for no token`() = runTest {
        access.on = false

        push.register()

        assertEquals(0, tokens.asks.get())
        assertEquals(emptyList<String>(), device.requests)
    }

    @Test
    fun `a start after they are turned on in Android settings sends the token`() = runTest {
        access.on = false
        push.register()

        access.on = true
        push.register()

        assertEquals(listOf(sandbox("example-token-one")), device.requests)
    }

    @Test
    fun `notifications off in Android settings on Android 12 send nothing after Turn on`() = runTest {
        access.asksPermission = false
        access.on = false
        store.record(NotifyAnswer.TURNED_ON)

        push.register()

        assertEquals(emptyList<String>(), device.requests)
    }

    @Test
    fun `an unreadable digest sends the token`() = runTest {
        push.register()
        disk.failRead = true

        push.register()

        assertEquals(2, device.requests.size)
    }

    @Test
    fun `a digest that cannot be kept sends the token again`() = runTest {
        disk.failWrite = true
        push.register()
        disk.failWrite = false

        push.register()

        assertEquals(2, device.requests.size)
        assertNotNull(store.digest())
    }

    @Test
    fun `a digest that cannot be dropped still deletes the token`() = runTest {
        push.register()
        disk.failWrite = true

        push.forget()

        assertEquals(1, tokens.deletes.get())
    }

    @Test
    fun `a cancelled send records nothing and lets the next one go`() = runTest {
        val release = CountDownLatch(1)
        device.firstWaits = release
        val sending = launch(io) { push.register() }
        assertTrue(device.arrived())

        sending.cancelAndJoin()
        release.countDown()
        assertNull(store.digest())
        push.register()

        assertEquals(2, device.requests.size)
        assertNotNull(store.digest())
    }

    @Test
    fun `a registration in the background sends the token`() = runTest {
        push.registerInBackground()
        settle()

        assertEquals(listOf(sandbox("example-token-one")), device.requests)
    }

    private fun registration(environment: PushEnvironment) =
        DevicePushRegistration(api, tokens, store, access, environment, { retries.incrementAndGet() }, scope)

    /** A sign-out whose deletion failed; the next one gives the device a new token. */
    private suspend fun owedDeletion() {
        tokens.deletion = {}
        push.unregister()
        push.forget()
        device.requests.clear()
        tokens.deletion = { done ->
            tokens.token = "example-token-two"
            done()
        }
    }

    /** Waits for what the registration started in its own scope. */
    private suspend fun settle() {
        scope.coroutineContext.job.children.toList().joinAll()
    }

    private fun DeviceServer.arrived(): Boolean = firstArrived.await(DeviceServer.WAIT_SECONDS, TimeUnit.SECONDS)

    private companion object {
        const val CLEARED = """PUT /api/me/devices/current {"push_token":""}"""

        fun sandbox(token: String): String =
            """PUT /api/me/devices/current {"push_token":"$token","push_environment":"sandbox"}"""

        fun production(token: String): String =
            """PUT /api/me/devices/current {"push_token":"$token","push_environment":"production"}"""
    }
}
