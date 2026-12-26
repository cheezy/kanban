package com.stridelikeaboss.core.data

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.auth.SessionTokens
import com.stridelikeaboss.core.auth.SessionWriter
import com.stridelikeaboss.core.auth.TokenPair
import com.stridelikeaboss.core.network.ApiClient
import com.stridelikeaboss.core.network.AppUpdateState
import com.stridelikeaboss.core.network.AppVersion
import com.stridelikeaboss.core.network.StrideApi
import java.time.Clock
import java.time.LocalTime
import java.time.ZoneOffset
import java.util.concurrent.Executors
import kotlinx.coroutines.ExecutorCoroutineDispatcher
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.test.runTest
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** The settings' requests and their contract statuses through the real client, and what the screen is told. */
@RunWith(AndroidJUnit4::class)
class SettingsStatusTest {
    @get:Rule
    internal val rule = CacheRule()

    private val server = MockWebServer()
    private val update = AppUpdateState { url -> "link:$url" }
    private lateinit var io: ExecutorCoroutineDispatcher
    private var shown = false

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
    fun `a load asks for the person's settings`() = runTest {
        server.enqueue(answer(200, SETTINGS))

        assertEquals(SettingsLoad.Loaded, load())
        assertEquals("GET /api/me/notification_settings", server.takeRequest().line())
        assertTrue(shown)
    }

    @Test
    fun `a switch this app does not know leaves the others as they are`() = runTest {
        val newer = SETTINGS.replace(""""agent_waiting":false""", """"agent_waiting":true,"a_later_event":true""")
        server.enqueue(answer(200, newer))
        var on = emptySet<PushEvent>()

        val loaded = repository().load { settings, _ ->
            on = settings.on
            true
        }

        assertEquals(SettingsLoad.Loaded, loaded)
        assertEquals(NotifyMode.DECISIONS.events + PushEvent.AGENT_WAITING, on)
    }

    @Test
    fun `a load whose sign-in cannot be refreshed fails`() = runTest {
        server.enqueue(answer(401, """{"error":"unauthorized"}"""))
        server.enqueue(answer(400, """{"error":"invalid_grant"}"""))

        assertEquals(SettingsLoad.Failed, load())
        assertEquals(2, server.requestCount)
        assertFalse(shown)
    }

    @Test
    fun `a load refused for the plan says so`() = runTest {
        server.enqueue(answer(403, PLAN_REQUIRED))

        assertEquals(SettingsLoad.PlanRequired, load())
        assertFalse(shown)
    }

    @Test
    fun `a load refused for any other reason fails`() = runTest {
        server.enqueue(answer(403, """{"error":"Forbidden"}"""))

        assertEquals(SettingsLoad.Failed, load())
    }

    @Test
    fun `a load answered 400 fails`() = runTest {
        server.enqueue(answer(400, """{"error":"bad_request"}"""))

        assertEquals(SettingsLoad.Failed, load())
    }

    @Test
    fun `a load answered 406 fails`() = runTest {
        server.enqueue(answer(406, """{"error":"not_acceptable"}"""))

        assertEquals(SettingsLoad.Failed, load())
    }

    @Test
    fun `a load answered 426 fails and asks for the update`() = runTest {
        server.enqueue(answer(426, UPDATE_REQUIRED))

        assertEquals(SettingsLoad.Failed, load())
        assertEquals("link:$STORE_URL", update.required.value?.storeLink)
    }

    @Test
    fun `a load answered 429 fails and is not asked again`() = runTest {
        server.enqueue(answer(429, """{"error":"rate_limited"}"""))

        assertEquals(SettingsLoad.Failed, load())
        assertEquals(1, server.requestCount)
    }

    @Test
    fun `a load answered 500 fails`() = runTest {
        server.enqueue(answer(500, """{"error":"Internal server error"}"""))

        assertEquals(SettingsLoad.Failed, load())
    }

    @Test
    fun `a load with no body fails`() = runTest {
        server.enqueue(answer(200, ""))

        assertEquals(SettingsLoad.Failed, load())
        assertFalse(shown)
    }

    @Test
    fun `a load with a time the app cannot read fails`() = runTest {
        server.enqueue(answer(200, SETTINGS.replace("21:30", "half nine")))

        assertEquals(SettingsLoad.Failed, load())
        assertFalse(shown)
    }

    @Test
    fun `a mode sends all nine switches with it`() = runTest {
        val body = saved(SettingsChange.Mode(NotifyMode.DECISIONS))

        assertEquals(
            """{"mode":"decisions","switches":{"review_requested":true,"task_unclaimed":true,""" +
                """"claim_expired":true,"after_goal_failed":true,"task_reviewed":false,""" +
                """"goal_completed":false,"target_status_changed":false,"mentioned":false,""" +
                """"agent_waiting":false}}""",
            body
        )
    }

    @Test
    fun `Every event sends all nine switches on`() = runTest {
        val body = saved(SettingsChange.Mode(NotifyMode.EVERY)).orEmpty()

        assertTrue(body.startsWith("""{"mode":"every","switches":{"""))
        assertEquals(9, Regex(":true").findAll(body).count())
    }

    @Test
    fun `an event sends its one switch`() = runTest {
        assertEquals(
            """{"switches":{"mentioned":false}}""",
            saved(SettingsChange.Event(PushEvent.MENTIONED, on = false))
        )
    }

    @Test
    fun `quiet hours with no zone given leave the server's out`() = runTest {
        assertEquals("""{"quiet_hours_enabled":true}""", saved(SettingsChange.QuietHours(on = true, zone = null)))
    }

    @Test
    fun `quiet hours with a zone given send it`() = runTest {
        assertEquals(
            """{"quiet_hours_enabled":true,"time_zone":"Asia/Tokyo"}""",
            saved(SettingsChange.QuietHours(on = true, zone = "Asia/Tokyo"))
        )
    }

    @Test
    fun `a start is sent as hours and minutes of two digits`() = runTest {
        assertEquals("""{"quiet_start":"07:05"}""", saved(SettingsChange.Start(LocalTime.of(7, 5))))
    }

    @Test
    fun `an end at midnight is sent as 00_00`() = runTest {
        assertEquals("""{"quiet_end":"00:00"}""", saved(SettingsChange.End(LocalTime.MIDNIGHT)))
    }

    @Test
    fun `a zone is sent as its IANA name`() = runTest {
        assertEquals("""{"time_zone":"Asia/Tokyo"}""", saved(SettingsChange.Zone("Asia/Tokyo")))
    }

    @Test
    fun `a zone the server does not know is refused as one`() = runTest {
        server.enqueue(answer(422, """{"errors":{"time_zone":["is not a known time zone"]}}"""))

        assertEquals(SettingsSave.Refused(SaveRefusal.ZONE_UNKNOWN), save())
    }

    @Test
    fun `a start the server refuses is the same time`() = runTest {
        server.enqueue(answer(422, """{"errors":{"quiet_start":["must differ from quiet_end"]}}"""))

        assertEquals(SettingsSave.Refused(SaveRefusal.SAME_TIME), save())
    }

    @Test
    fun `an end the server refuses is the same time`() = runTest {
        server.enqueue(answer(422, """{"errors":{"quiet_end":["must differ from quiet_start"]}}"""))

        assertEquals(SettingsSave.Refused(SaveRefusal.SAME_TIME), save())
    }

    @Test
    fun `a 422 about another field is not saved`() = runTest {
        server.enqueue(answer(422, """{"errors":{"mode":["is invalid"]}}"""))

        assertEquals(SettingsSave.Refused(SaveRefusal.NOT_SAVED), save())
    }

    @Test
    fun `a save refused for the plan says so`() = runTest {
        server.enqueue(answer(403, PLAN_REQUIRED))

        assertEquals(SettingsSave.PlanRequired, save())
    }

    @Test
    fun `a save refused for any other reason is not saved`() = runTest {
        server.enqueue(answer(403, """{"error":"Forbidden"}"""))

        assertEquals(SettingsSave.Refused(SaveRefusal.NOT_SAVED), save())
    }

    @Test
    fun `a save answered 400 is not saved`() = runTest {
        server.enqueue(answer(400, """{"error":"bad_request"}"""))

        assertEquals(SettingsSave.Refused(SaveRefusal.NOT_SAVED), save())
    }

    @Test
    fun `a save answered 406 is not saved`() = runTest {
        server.enqueue(answer(406, """{"error":"not_acceptable"}"""))

        assertEquals(SettingsSave.Refused(SaveRefusal.NOT_SAVED), save())
    }

    @Test
    fun `a save answered 426 is not saved and asks for the update`() = runTest {
        server.enqueue(answer(426, UPDATE_REQUIRED))

        assertEquals(SettingsSave.Refused(SaveRefusal.NOT_SAVED), save())
        assertEquals("link:$STORE_URL", update.required.value?.storeLink)
    }

    @Test
    fun `a save answered 429 is not saved`() = runTest {
        server.enqueue(answer(429, """{"error":"rate_limited"}"""))

        assertEquals(SettingsSave.Refused(SaveRefusal.NOT_SAVED), save())
        assertEquals(1, server.requestCount)
    }

    @Test
    fun `a save answered 500 is not saved`() = runTest {
        server.enqueue(answer(500, """{"error":"Internal server error"}"""))

        assertEquals(SettingsSave.Refused(SaveRefusal.NOT_SAVED), save())
    }

    @Test
    fun `a save whose sign-in cannot be refreshed is not saved`() = runTest {
        server.enqueue(answer(401, """{"error":"unauthorized"}"""))
        server.enqueue(answer(400, """{"error":"invalid_grant"}"""))

        assertEquals(SettingsSave.Refused(SaveRefusal.NOT_SAVED), save())
        assertEquals(2, server.requestCount)
    }

    @Test
    fun `a save answered with no body is not saved`() = runTest {
        server.enqueue(answer(200, ""))

        assertEquals(SettingsSave.Refused(SaveRefusal.NOT_SAVED), save())
    }

    @Test
    fun `a save offline is not saved`() = runTest {
        val repository = repository()
        server.close()

        assertEquals(
            SettingsSave.Refused(SaveRefusal.NOT_SAVED),
            repository.save(SettingsChange.Zone("Asia/Tokyo"))
        )
    }

    @Test
    fun `an account the server refuses is none`() = runTest {
        server.enqueue(answer(429, """{"error":"rate_limited"}"""))

        assertNull(repository().account())
        assertEquals("GET /api/me", server.takeRequest().line())
    }

    @Test
    fun `an account with no body is none`() = runTest {
        server.enqueue(answer(200, ""))

        assertNull(repository().account())
    }

    @Test
    fun `a revoke signs this device out`() = runTest {
        server.enqueue(MockResponse.Builder().code(204).build())

        session().revoke()

        assertEquals("DELETE /api/me/devices/current", server.takeRequest().line())
    }

    @Test
    fun `a revoke the server fails stops nothing`() = runTest {
        server.enqueue(answer(500, """{"error":"Internal server error"}"""))

        succeeds { session().revoke() }

        assertEquals(1, server.requestCount)
    }

    @Test
    fun `a revoke answered 429 stops nothing`() = runTest {
        server.enqueue(answer(429, """{"error":"rate_limited"}"""))

        succeeds { session().revoke() }

        assertEquals(1, server.requestCount)
    }

    @Test
    fun `a revoke whose sign-in cannot be refreshed stops nothing`() = runTest {
        server.enqueue(answer(401, """{"error":"unauthorized"}"""))
        server.enqueue(answer(400, """{"error":"invalid_grant"}"""))

        succeeds { session().revoke() }

        assertEquals(2, server.requestCount)
    }

    @Test
    fun `a revoke with no server stops nothing`() = runTest {
        val session = session()
        server.close()

        assertEquals(Unit, succeeds { session.revoke() })
    }

    /** What the server was sent for [change], which it takes. */
    private suspend fun saved(change: SettingsChange): String? {
        server.enqueue(answer(200, SETTINGS))
        assertTrue(repository().save(change) is SettingsSave.Saved)
        val request = server.takeRequest()
        assertEquals("PUT /api/me/notification_settings", request.line())
        return request.body?.utf8()
    }

    private suspend fun save(): SettingsSave = repository().save(SettingsChange.Zone("Asia/Tokyo"))

    private suspend fun load(): SettingsLoad = repository().load { _, _ ->
        shown = true
        true
    }

    private fun repository(): SettingsRepository = SettingsRepository(
        api = client(),
        cache = rule.cache(),
        network = emptyFlow(),
        clock = Clock.fixed(CacheRule.NOW, ZoneOffset.UTC)
    )

    private fun session(): DeviceSession = StoredDeviceSession(client(), rule.cache()) { true }

    private fun client(): StrideApi = ApiClient.create(
        baseUrl = server.url("/").toString(),
        version = AppVersion.of("1.2.3", 42),
        tokens = StoredTokens,
        update = update,
        cleanups = emptySet(),
        io = io
    )

    private fun mockwebserver3.RecordedRequest.line(): String = "$method ${url.encodedPath}"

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
        const val PLAN_REQUIRED = """{"error":"plan_required"}"""
        const val SETTINGS =
            """{"data":{"mode":"decisions","switches":{"review_requested":true,"task_unclaimed":true,""" +
                """"claim_expired":true,"after_goal_failed":true,"task_reviewed":false,"goal_completed":false,""" +
                """"target_status_changed":false,"mentioned":false,"agent_waiting":false},""" +
                """"quiet_hours_enabled":true,"quiet_start":"21:30","quiet_end":"06:15","time_zone":"Asia/Kolkata"}}"""

        fun answer(code: Int, body: String): MockResponse = MockResponse.Builder()
            .code(code)
            .addHeader("Content-Type", "application/json")
            .body(body)
            .build()
    }
}
