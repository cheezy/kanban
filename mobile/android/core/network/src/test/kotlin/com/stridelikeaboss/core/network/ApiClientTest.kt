package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.auth.AuthorizationGrant
import com.stridelikeaboss.core.auth.DeviceClass
import com.stridelikeaboss.core.auth.DeviceDetails
import com.stridelikeaboss.core.auth.SignInError
import com.stridelikeaboss.core.auth.SignInException
import com.stridelikeaboss.core.network.fixtures.SharedFixtures
import com.stridelikeaboss.core.network.generated.infrastructure.ClientError
import com.stridelikeaboss.core.network.generated.infrastructure.ClientException
import com.stridelikeaboss.core.network.generated.infrastructure.ServerException
import com.stridelikeaboss.core.network.generated.models.MeCaptureRequest
import com.stridelikeaboss.core.network.generated.models.OAuthRevokeRequest
import java.io.IOException
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExecutorCoroutineDispatcher
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.SerializationException
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.RecordedRequest
import mockwebserver3.SocketEffect
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class ApiClientTest {
    private val server = MockWebServer()
    private val tokens = FakeSessionTokens()
    private val update = AppUpdateState { url -> "link:$url" }
    private val cache = RecordingCleanup()
    private val push = RecordingCleanup()
    private lateinit var pool: ExecutorService
    private lateinit var io: ExecutorCoroutineDispatcher

    @Before
    fun start() {
        server.start()
        pool = Executors.newFixedThreadPool(THREADS)
        io = pool.asCoroutineDispatcher()
    }

    @After
    fun stop() {
        io.close()
        server.close()
    }

    private fun api(on: CoroutineDispatcher = io, sleep: (Long) -> Unit = {}): StrideApi = ApiClient.create(
        baseUrl = server.url("/").toString(),
        version = AppVersion.of("1.2.3", 42),
        tokens = tokens,
        update = update,
        cleanups = setOf(cache, push),
        io = on,
        readRetry = ReadRetryInterceptor(PAUSE, sleep)
    )

    @Test
    fun `a refresh needs no free thread of the client's dispatcher`() = runTest {
        server.enqueue(status(401))
        server.enqueue(ok(newTokens()))
        server.enqueue(ok(ME))
        val one = Executors.newSingleThreadExecutor().asCoroutineDispatcher()

        // On the client's one thread, the token lookup and the refresh would wait for that thread for ever,
        // and a cancel cannot end that wait: the request runs outside the test's scope, so the test fails
        // rather than hangs.
        val request = CoroutineScope(Dispatchers.Default).async { api(on = one).getMe() }
        val answered = withContext(Dispatchers.Default) {
            withTimeoutOrNull(TIMEOUT_SECONDS * 1_000) { request.await() }
        }
        one.close()

        assertTrue("the request finished", answered != null)
        assertEquals(SECOND, tokens.pair)
    }

    @Test
    fun `adds the version and platform headers`() = runTest {
        server.enqueue(ok(ME))

        api().getMe()

        val request = server.takeRequest()
        assertEquals("android/1.2.3 (42)", request.headers["X-Stride-App"])
        assertEquals("Bearer access-one", request.headers["Authorization"])
    }

    @Test
    fun `refreshes once on 401 and retries`() = runTest {
        server.enqueue(status(401))
        server.enqueue(ok(newTokens()))
        server.enqueue(ok(ME))

        api().getMe()

        assertEquals("Bearer access-one", server.takeRequest().headers["Authorization"])
        val refresh = server.takeRequest()
        assertEquals("POST", refresh.method)
        assertEquals("/oauth/token", refresh.url.encodedPath)
        assertNull(refresh.url.query)
        assertNull(refresh.headers["Authorization"])
        assertEquals("android/1.2.3 (42)", refresh.headers["X-Stride-App"])
        val form = refresh.body!!.utf8()
        assertTrue(form, form.contains("grant_type=refresh_token"))
        assertTrue(form, form.contains("client_id=stride-android"))
        assertTrue(form, form.contains("refresh_token=refresh-one"))
        assertEquals("Bearer access-two", server.takeRequest().headers["Authorization"])
        assertEquals(SECOND, tokens.pair)
        assertEquals(3, server.requestCount)
    }

    @Test
    fun `a 401 after the refresh is not refreshed again`() = runTest {
        server.enqueue(status(401))
        server.enqueue(ok(newTokens()))
        server.enqueue(status(401))

        val error = failure<ClientException> { api().getMe() }

        assertEquals(401, error.statusCode)
        assertEquals(3, server.requestCount)
        assertEquals(SECOND, tokens.pair)
    }

    @Test
    fun `a failed refresh signs the app out`() = runTest {
        server.enqueue(status(401))
        server.enqueue(status(400, INVALID_GRANT))

        failure<SessionException.SignedOut> { api().getMe() }

        assertNull(tokens.pair)
        failure<SessionException.SignedOut> { api().getMe() }
        assertEquals(2, server.requestCount)
    }

    @Test
    fun `an unavailable refresh keeps the sign-in`() = runTest {
        server.enqueue(status(401))
        server.enqueue(status(503))

        failure<SessionException.RefreshUnavailable> { api().getMe() }

        assertEquals(FIRST, tokens.pair)
        assertEquals(0, cache.runs.get())
        assertEquals(2, server.requestCount)
    }

    @Test
    fun `a refused refresh clears the cache and the push token`() = runTest {
        server.enqueue(status(401))
        server.enqueue(status(400, INVALID_GRANT))

        failure<SessionException.SignedOut> { api().getMe() }

        assertEquals(1, cache.runs.get())
        assertEquals(1, push.runs.get())
    }

    @Test
    fun `426 switches to update required`() = runTest {
        server.enqueue(status(426, updateRequired("https://play.google.com/store/apps/details?id=x")))

        val error = failure<ClientException> { api().getMe() }

        assertEquals(426, error.statusCode)
        val body = (error.response as ClientError<*>).body as String
        assertTrue(body, body.contains("store_url"))
        assertEquals(UpdateRequired("link:https://play.google.com/store/apps/details?id=x"), update.required.value)
    }

    @Test
    fun `a 426 on the refresh request switches to update required`() = runTest {
        server.enqueue(status(401))
        server.enqueue(status(426, updateRequired("https://play.google.com/store/apps/details?id=y")))

        failure<SessionException.RefreshUnavailable> { api().getMe() }

        assertEquals(UpdateRequired("link:https://play.google.com/store/apps/details?id=y"), update.required.value)
        assertEquals(FIRST, tokens.pair)
        assertEquals(0, cache.runs.get())
    }

    @Test
    fun `parallel 401s share one refresh`() = runTest {
        val refreshes = AtomicInteger()
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse = when {
                request.url.encodedPath == "/oauth/token" -> {
                    refreshes.incrementAndGet()
                    ok(newTokens())
                }

                request.headers["Authorization"] == "Bearer access-two" -> ok(ME)

                else -> status(401)
            }
        }
        val api = api()

        List(PARALLEL) { async(io) { api.getMe() } }.awaitAll()

        assertEquals(1, refreshes.get())
        assertEquals(SECOND, tokens.pair)
    }

    @Test
    fun `a read is repeated once while the server restarts`() = runTest {
        server.enqueue(status(503))
        server.enqueue(ok(ME))

        api().getMe()

        assertEquals(2, server.requestCount)
    }

    @Test
    fun `a read is repeated once after the connection drops`() = runTest {
        server.enqueue(MockResponse.Builder().onResponseStart(SocketEffect.CloseSocket()).build())
        server.enqueue(ok(ME))

        api().getMe()

        assertEquals(2, server.requestCount)
    }

    @Test
    fun `a read is repeated once after a gateway timeout`() = runTest {
        server.enqueue(status(504))
        server.enqueue(ok(ME))

        api().getMe()

        assertEquals(2, server.requestCount)
    }

    @Test
    fun `a read is repeated only once`() = runTest {
        server.enqueue(status(502))
        server.enqueue(status(504))
        server.enqueue(ok(ME))

        val error = failure<ServerException> { api().getMe() }

        assertEquals(504, error.statusCode)
        assertEquals(2, server.requestCount)
    }

    @Test
    fun `a write is never repeated`() = runTest {
        server.enqueue(MockResponse.Builder().code(503).addHeader("Retry-After", "0").build())
        server.enqueue(ok(CAPTURE))

        failure<ServerException> { api().captureMyTask(CAPTURE_REQUEST) }

        assertEquals(1, server.requestCount)
    }

    @Test
    fun `a write is not repeated after the connection drops`() = runTest {
        server.enqueue(MockResponse.Builder().onResponseStart(SocketEffect.CloseSocket()).build())
        server.enqueue(ok(CAPTURE))

        failure<IOException> { api().captureMyTask(CAPTURE_REQUEST) }

        assertEquals(1, server.requestCount)
    }

    @Test
    fun `a write on a reused connection that drops is not sent again`() = runTest {
        server.enqueue(ok(ME))
        server.enqueue(MockResponse.Builder().onResponseStart(SocketEffect.CloseSocket()).build())
        server.enqueue(ok(CAPTURE))
        val api = api()
        api.getMe()

        failure<IOException> { api.captureMyTask(CAPTURE_REQUEST) }

        assertEquals(2, server.requestCount)
    }

    @Test
    fun `a read cancelled during the pause is not repeated`() = runTest {
        server.enqueue(status(503))
        server.enqueue(ok(ME))
        val paused = CountDownLatch(1)
        val api = api { millis ->
            paused.countDown()
            CountDownLatch(1).await(millis, TimeUnit.MILLISECONDS)
        }

        val job = launch(io) { api.getMe() }
        assertTrue(paused.await(TIMEOUT_SECONDS, TimeUnit.SECONDS))
        job.cancel()
        job.join()

        server.takeRequest()
        assertNull(server.takeRequest(SHORT_WAIT_MILLIS, TimeUnit.MILLISECONDS))
        assertEquals(1, server.requestCount)
    }

    @Test
    fun `a redirect is not followed`() = runTest {
        server.enqueue(MockResponse.Builder().code(302).addHeader("Location", "/elsewhere").build())
        server.enqueue(ok(ME))

        failure<UnsupportedOperationException> { api().getMe() }

        assertEquals(1, server.requestCount)
    }

    @Test
    fun `a 200 with no body is an answer the app cannot read`() = runTest {
        server.enqueue(ok(""))

        failure<SerializationException> { api().getMe() }
    }

    @Test
    fun `the plan question takes a 200 with no body as unknown`() = runTest {
        server.enqueue(ok(""))

        assertEquals(AppAccess.UNKNOWN, ApiAppAccess(api()).load())
    }

    @Test
    fun `the shell takes decisions answered by a 200 with no body as no count`() = runTest {
        server.enqueue(ok(ME))
        server.enqueue(ok(""))

        assertEquals(ShellSummary(name = "Alex Example", waiting = null), ApiShellSummary(api()).load())
    }

    @Test
    fun `a token exchange answered by a 200 with no body fails the sign-in`() = runTest {
        server.enqueue(ok(""))

        val failed = failure<SignInException> { ApiTokenExchange(api()).exchange(GRANT) }

        assertEquals(SignInError.FAILED, failed.error)
    }

    @Test
    fun `the OAuth requests carry no token and are never refreshed`() = runTest {
        server.enqueue(status(401))

        failure<ClientException> {
            api().oauthRevoke(OAuthRevokeRequest("token", OAuthRevokeRequest.ClientId.stride_android))
        }

        assertNull(server.takeRequest().headers["Authorization"])
        assertEquals(1, server.requestCount)
    }

    @Test
    fun `nothing is sent when no one is signed in`() = runTest {
        tokens.pair = null

        failure<SessionException.SignedOut> { api().getMe() }

        assertEquals(0, server.requestCount)
    }

    @Test
    fun `nothing is sent while the token store fails`() = runTest {
        tokens.readFailures = 1

        failure<SessionException.TokenStoreUnavailable> { api().getMe() }

        assertEquals(0, server.requestCount)
        assertEquals(FIRST, tokens.pair)
    }

    @Test
    fun `the client pauses a second before it repeats a read`() = runTest {
        server.enqueue(status(503))
        server.enqueue(ok(ME))
        val asked = CopyOnWriteArrayList<Long>()
        val api = ApiClient.create(
            baseUrl = server.url("/").toString(),
            version = AppVersion.of("1.2.3", 42),
            tokens = tokens,
            update = update,
            cleanups = setOf(cache, push),
            io = io,
            readRetry = ApiClient.readRetry { asked.add(it) }
        )

        api.getMe()

        assertEquals(2, server.requestCount)
        assertEquals(listOf(1_000L), asked.toList())
    }

    private fun newTokens() = """
        {"access_token":"access-two","token_type":"Bearer","expires_in":3600,"refresh_token":"refresh-two"}
    """.trimIndent()

    private companion object {
        const val THREADS = 8
        const val PARALLEL = 5
        const val PAUSE = 60_000L
        const val TIMEOUT_SECONDS = 5L
        const val SHORT_WAIT_MILLIS = 300L
        val ME = SharedFixtures.body("getMe")
        val CAPTURE = SharedFixtures.body("captureMyTask")
        val CAPTURE_REQUEST = MeCaptureRequest(boardId = 1, type = MeCaptureRequest.Type.work, title = "t")
        const val INVALID_GRANT = """{"error":"invalid_grant","error_description":"The refresh token was used."}"""
        val GRANT = AuthorizationGrant(
            code = "the-code",
            codeVerifier = "the-verifier",
            redirectUri = "https://www.stridelikeaboss.com/oauth/callback",
            device = DeviceDetails.of(name = "Pixel 7", deviceClass = DeviceClass.PHONE),
            approvalPublicKey = "the-public-key"
        )

        fun ok(body: String): MockResponse = MockResponse.Builder()
            .code(200)
            .addHeader("Content-Type", "application/json")
            .body(body)
            .build()

        fun status(code: Int, body: String = "{}"): MockResponse = MockResponse.Builder()
            .code(code)
            .addHeader("Content-Type", "application/json")
            .body(body)
            .build()

        fun updateRequired(storeUrl: String) =
            """{"error":"app_update_required","min_version":"9.0.0","store_url":"$storeUrl"}"""
    }
}
