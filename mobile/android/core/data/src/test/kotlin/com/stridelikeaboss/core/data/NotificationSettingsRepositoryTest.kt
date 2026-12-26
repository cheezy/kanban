package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.auth.SessionTokens
import com.stridelikeaboss.core.auth.SessionWriter
import com.stridelikeaboss.core.auth.TokenPair
import com.stridelikeaboss.core.network.ApiClient
import com.stridelikeaboss.core.network.AppUpdateState
import com.stridelikeaboss.core.network.AppVersion
import java.time.LocalTime
import java.util.concurrent.Executors
import kotlinx.coroutines.ExecutorCoroutineDispatcher
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.test.runTest
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** Each answer the real client can give the push settings, and what the repository makes of it. */
class NotificationSettingsRepositoryTest {
    private val server = MockWebServer()
    private val update = AppUpdateState { url -> "link:$url" }
    private lateinit var io: ExecutorCoroutineDispatcher

    @Before
    fun start() {
        server.start()
        io = Executors.newFixedThreadPool(2).asCoroutineDispatcher()
    }

    @After
    fun stop() {
        io.close()
        server.close()
    }

    @Test
    fun `a load reads the settings the server holds`() = runTest {
        server.enqueue(answer(200, settings(mode = "every", quiet = false, zone = "\"Asia/Kolkata\"")))

        assertEquals(
            NotificationPreferences(
                mode = NotifyMode.EVERY,
                quietHoursEnabled = false,
                quietStart = LocalTime.of(21, 30),
                quietEnd = LocalTime.of(6, 15),
                timeZone = "Asia/Kolkata"
            ),
            repository().load()
        )
        val request = server.takeRequest()
        assertEquals("GET /api/me/notification_settings", "${request.method} ${request.url.encodedPath}")
    }

    @Test
    fun `a load of settings with no zone says so`() = runTest {
        server.enqueue(answer(200, settings(zone = "null")))

        val loaded = repository().load()
        assertEquals(LocalTime.of(21, 30), loaded?.quietStart)
        assertNull(loaded?.timeZone)
    }

    @Test
    fun `decisions is read as decisions`() = runTest {
        server.enqueue(answer(200, settings(mode = "decisions", quiet = true)))

        val loaded = repository().load()
        assertEquals(NotifyMode.DECISIONS, loaded?.mode)
        assertEquals(true, loaded?.quietHoursEnabled)
    }

    @Test
    fun `a mode the app does not know is read as decisions only`() = runTest {
        server.enqueue(answer(200, settings(mode = "brand_new_mode")))

        assertEquals(NotifyMode.DECISIONS, repository().load()?.mode)
    }

    @Test
    fun `a time the app cannot read is no answer`() = runTest {
        server.enqueue(answer(200, settings(start = "10pm")))

        assertNull(repository().load())
    }

    @Test
    fun `a load with no body is no answer`() = runTest {
        server.enqueue(answer(200, ""))

        assertNull(repository().load())
    }

    @Test
    fun `a load refused for the plan is no answer`() = runTest {
        server.enqueue(answer(403, PLAN_REQUIRED))

        assertNull(repository().load())
    }

    @Test
    fun `a load refused for any other reason is no answer`() = runTest {
        server.enqueue(answer(403, """{"error":"Forbidden"}"""))

        assertNull(repository().load())
    }

    @Test
    fun `a load answered 429 is no answer`() = runTest {
        server.enqueue(answer(429, """{"error":"rate_limited"}"""))

        assertNull(repository().load())
    }

    @Test
    fun `a load answered 500 is no answer`() = runTest {
        server.enqueue(answer(500, """{"error":"Internal server error"}"""))

        assertNull(repository().load())
    }

    @Test
    fun `a load answered 426 is no answer and asks for the update`() = runTest {
        server.enqueue(answer(426, UPDATE_REQUIRED))

        assertNull(repository().load())
        assertEquals("link:$STORE_URL", update.required.value?.storeLink)
    }

    @Test
    fun `a load whose sign-in cannot be refreshed is no answer`() = runTest {
        server.enqueue(answer(401, """{"error":"unauthorized"}"""))
        server.enqueue(answer(400, """{"error":"invalid_grant"}"""))

        assertNull(repository().load())
        assertEquals(2, server.requestCount)
    }

    @Test
    fun `a load offline is no answer`() = runTest {
        val repository = repository()
        server.close()

        assertNull(repository.load())
    }

    @Test
    fun `a save with no zone leaves time_zone out`() = runTest {
        server.enqueue(answer(200, settings()))

        assertTrue(repository().save(NotificationChoice(NotifyMode.DECISIONS, true, timeZone = null)))
        val request = server.takeRequest()
        assertEquals("PUT /api/me/notification_settings", "${request.method} ${request.url.encodedPath}")
        assertEquals("""{"mode":"decisions","quiet_hours_enabled":true}""", request.body?.utf8())
    }

    @Test
    fun `a save with a zone sends it`() = runTest {
        server.enqueue(answer(200, settings()))

        assertTrue(repository().save(NotificationChoice(NotifyMode.EVERY, false, timeZone = "Asia/Kolkata")))
        assertEquals(
            """{"mode":"every","quiet_hours_enabled":false,"time_zone":"Asia/Kolkata"}""",
            server.takeRequest().body?.utf8()
        )
    }

    @Test
    fun `a save answered 422 is refused`() = runTest {
        server.enqueue(answer(422, """{"errors":{"time_zone":["is invalid"]}}"""))

        assertFalse(save())
    }

    @Test
    fun `a save refused for the plan is refused`() = runTest {
        server.enqueue(answer(403, PLAN_REQUIRED))

        assertFalse(save())
    }

    @Test
    fun `a save refused for any other reason is refused`() = runTest {
        server.enqueue(answer(403, """{"error":"Forbidden"}"""))

        assertFalse(save())
    }

    @Test
    fun `a save answered 429 is refused`() = runTest {
        server.enqueue(answer(429, """{"error":"rate_limited"}"""))

        assertFalse(save())
    }

    @Test
    fun `a save answered 500 is refused`() = runTest {
        server.enqueue(answer(500, """{"error":"Internal server error"}"""))

        assertFalse(save())
    }

    @Test
    fun `a save answered with no body is refused`() = runTest {
        server.enqueue(answer(200, ""))

        assertFalse(save())
    }

    @Test
    fun `a save answered 426 is refused and asks for the update`() = runTest {
        server.enqueue(answer(426, UPDATE_REQUIRED))

        assertFalse(save())
        assertEquals("link:$STORE_URL", update.required.value?.storeLink)
    }

    @Test
    fun `a save whose sign-in cannot be refreshed is refused`() = runTest {
        server.enqueue(answer(401, """{"error":"unauthorized"}"""))
        server.enqueue(answer(400, """{"error":"invalid_grant"}"""))

        assertFalse(save())
        assertEquals(2, server.requestCount)
    }

    @Test
    fun `a save offline is refused`() = runTest {
        val repository = repository()
        server.close()

        assertFalse(repository.save(NotificationChoice(NotifyMode.DECISIONS, true, timeZone = null)))
    }

    private suspend fun save(): Boolean =
        repository().save(NotificationChoice(NotifyMode.DECISIONS, true, timeZone = null))

    private fun repository(): NotificationSettingsRepository = NotificationSettingsRepository.create(
        ApiClient.create(
            baseUrl = server.url("/").toString(),
            version = AppVersion.of("1.2.3", 42),
            tokens = StoredTokens,
            update = update,
            cleanups = emptySet(),
            io = io
        )
    )

    /** A signed-in pair that no request here refreshes. */
    private object StoredTokens : SessionTokens {
        override suspend fun read(): TokenPair = TokenPair("example-access", "example-refresh")

        @SessionWriter
        override suspend fun rotate(previous: TokenPair, next: TokenPair): Boolean = false

        @SessionWriter
        override suspend fun clear() = Unit
    }

    private companion object {
        const val STORE_URL = "https://play.google.com/store/apps/details?id=com.stridelikeaboss.app"
        const val UPDATE_REQUIRED = """{"error":"app_update_required","min_version":"9.0.0","store_url":"$STORE_URL"}"""
        const val PLAN_REQUIRED = """{"error":"plan_required","message":"Upgrade"}"""
        const val SWITCHES = """{"review_requested":true,"task_unclaimed":true,"claim_expired":true,""" +
            """"after_goal_failed":true,"task_reviewed":false,"goal_completed":false,""" +
            """"target_status_changed":false,"mentioned":true,"agent_waiting":false}"""

        fun settings(
            mode: String = "decisions",
            quiet: Boolean = true,
            start: String = "21:30",
            zone: String = "\"Europe/London\""
        ): String = """{"data":{"mode":"$mode","switches":$SWITCHES,"quiet_hours_enabled":$quiet,""" +
            """"quiet_start":"$start","quiet_end":"06:15","time_zone":$zone}}"""

        fun answer(code: Int, body: String): MockResponse = MockResponse.Builder()
            .code(code)
            .addHeader("Content-Type", "application/json")
            .body(body)
            .build()
    }
}
