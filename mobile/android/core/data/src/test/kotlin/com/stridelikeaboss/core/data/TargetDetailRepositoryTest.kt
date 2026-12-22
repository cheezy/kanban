package com.stridelikeaboss.core.data

import android.database.sqlite.SQLiteCantOpenDatabaseException
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.auth.SessionTokens
import com.stridelikeaboss.core.auth.SessionWriter
import com.stridelikeaboss.core.auth.TokenPair
import com.stridelikeaboss.core.network.ApiClient
import com.stridelikeaboss.core.network.AppUpdateState
import com.stridelikeaboss.core.network.AppVersion
import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import java.time.Clock
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset
import java.util.concurrent.Executors
import kotlinx.coroutines.ExecutorCoroutineDispatcher
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.test.runTest
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Each answer the real client can give `GET /api/me/targets/:id`, what the screen gets, and what the cache keeps. */
@RunWith(AndroidJUnit4::class)
class TargetDetailRepositoryTest {
    @get:Rule
    internal val rule = CacheRule()

    private val server = MockWebServer()
    private val update = AppUpdateState { url -> "link:$url" }
    private val fixtures = FixtureStrideApi()
    private lateinit var io: ExecutorCoroutineDispatcher
    private lateinit var cache: Cache

    @Before
    fun start() {
        server.start()
        io = Executors.newFixedThreadPool(2).asCoroutineDispatcher()
        cache = rule.cache()
    }

    @After
    fun stop() {
        io.close()
        server.close()
    }

    @Test
    fun `a load asks for the target and maps its header`() = runTest {
        val target = loaded(fixture("getMyTarget")).target

        assertEquals("1.0 launch", target.name)
        assertEquals("at_risk", target.status)
        assertEquals(LocalDate.of(2026, 12, 15), target.due)
        assertEquals(LocalDate.of(2026, 12, 19), target.estimate)
        assertEquals(listOf(6, 20), listOf(target.completed, target.total))
        assertEquals("/api/me/targets/$TARGET", server.takeRequest().url.encodedPath)
    }

    @Test
    fun `a load maps each member goal`() = runTest {
        val goals = loaded(fixture("getMyTarget")).goals

        val goal = TargetGoal(
            id = 4790,
            identifier = "G88",
            title = "Ship the Stride app",
            board = "Mobile",
            completed = false,
            counts = AgentGoalCounts(total = 9, completed = 4, doing = 2, review = 1, blocked = 0),
            waitingOnYou = 1,
            hookFailed = false
        )
        assertEquals(listOf(goal), goals)
    }

    @Test
    fun `a load maps the slip and the stalled goals`() = runTest {
        val risk = loaded(fixture("getMyTarget")).risk

        val stalled = StalledGoal(
            id = 4790,
            identifier = "G88",
            title = "Ship the Stride app",
            agents = listOf(StalledAgent("Claude", listOf(StallReason.STUCK)))
        )
        val slip = TargetSlip(estimate = LocalDate.of(2026, 12, 19), targetDate = LocalDate.of(2026, 12, 15))
        assertEquals(TargetRisk(slip, listOf(stalled)), risk)
    }

    @Test
    fun `a dormant agent maps to its reason`() = runTest {
        val body = fixture("getMyTarget").replace("\"stuck\"", "\"dormant\"")

        assertEquals(listOf(StallReason.DORMANT), reasons(body))
    }

    @Test
    fun `a reason the app does not know is left out`() = runTest {
        val body = fixture("getMyTarget").replace("\"stuck\"", "\"paused\", \"stuck\"")

        assertEquals(listOf(StallReason.STUCK), reasons(body))
    }

    @Test
    fun `a target with no risk has none`() = runTest {
        val body = fixture("getMyTarget").replaceAfter("\"risk\":", " null } }")

        assertNull(loaded(body).risk)
    }

    @Test
    fun `a goal the server calls completed is completed`() = runTest {
        val body = fixture("getMyTarget").replace("\"in_progress\"", "\"completed\"")

        assertEquals(listOf(true), loaded(body).goals.map { it.completed })
    }

    @Test
    fun `a goal's waiting count below 0 reads as 0`() = runTest {
        val body = fixture("getMyTarget").replace("\"waiting_on_you\": 1", "\"waiting_on_you\": -1")

        assertEquals(listOf(0), loaded(body).goals.map { it.waitingOnYou })
    }

    @Test
    fun `a target the person only views is shown and kept`() = runTest {
        val detail = loaded(fixture("getMyTarget").replace("\"owner\": true", "\"owner\": false"))

        assertFalse(detail.target.owner)
        assertEquals(detail, repository().cached(TARGET)?.detail)
    }

    @Test
    fun `the network state comes from the device`() = runTest {
        assertEquals(true, repository().online().first())
    }

    @Test
    fun `a target the screen showed is kept with its fetch time`() = runTest {
        server.enqueue(answer(200, fixture("getMyTarget")))

        repository().load(TARGET) { _, _ -> true }

        val kept = requireNotNull(repository().cached(TARGET))
        assertEquals("1.0 launch", kept.detail.target.name)
        assertEquals(NOW, kept.fetchedAt)
    }

    @Test
    fun `a target the screen did not show is not kept`() = runTest {
        server.enqueue(answer(200, fixture("getMyTarget")))

        repository().load(TARGET) { _, _ -> false }

        assertNull(repository().cached(TARGET))
    }

    @Test
    fun `a 404 forgets the cached target`() = runTest {
        keepTarget()
        server.enqueue(answer(404, """{"error":"Not found"}"""))

        val result = repository().load(TARGET) { _, _ -> error("a 404 shows nothing") }

        assertEquals(TargetLoad.GONE, result)
        assertNull(repository().cached(TARGET))
    }

    @Test
    fun `a 403 fails and keeps the cached target`() = runTest {
        keepTarget()
        server.enqueue(answer(403, """{"error":"forbidden"}"""))

        assertEquals(TargetLoad.FAILED, repository().load(TARGET) { _, _ -> true })
        assertNotNull(repository().cached(TARGET))
    }

    @Test
    fun `a 400 fails`() = runTest {
        server.enqueue(answer(400, """{"error":"bad_request"}"""))

        assertEquals(TargetLoad.FAILED, repository().load(TARGET) { _, _ -> true })
    }

    @Test
    fun `a 406 fails`() = runTest {
        server.enqueue(answer(406, """{"error":"not_acceptable"}"""))

        assertEquals(TargetLoad.FAILED, repository().load(TARGET) { _, _ -> true })
    }

    @Test
    fun `a 429 fails`() = runTest {
        server.enqueue(answer(429, """{"error":"rate_limited"}"""))

        assertEquals(TargetLoad.FAILED, repository().load(TARGET) { _, _ -> true })
    }

    @Test
    fun `a 426 fails and asks for the update`() = runTest {
        server.enqueue(answer(426, UPDATE_REQUIRED))

        assertEquals(TargetLoad.FAILED, repository().load(TARGET) { _, _ -> true })
        assertEquals("link:$STORE_URL", update.required.value?.storeLink)
    }

    @Test
    fun `a load whose sign-in cannot be refreshed shows nothing and keeps no copy`() = runTest {
        server.enqueue(answer(401, """{"error":"unauthorized"}"""))
        server.enqueue(answer(400, """{"error":"invalid_grant"}"""))
        var shown = false
        val repository = repository()

        val load = repository.load(TARGET) { _, _ ->
            shown = true
            true
        }

        assertEquals(TargetLoad.FAILED, load)
        assertEquals(2, server.requestCount)
        assertFalse(shown)
        assertNull(repository.cached(TARGET))
    }

    @Test
    fun `a 200 with no body fails`() = runTest {
        server.enqueue(answer(200, ""))

        assertEquals(TargetLoad.FAILED, repository().load(TARGET) { _, _ -> true })
    }

    @Test
    fun `a body missing a required field fails`() = runTest {
        server.enqueue(answer(200, """{"data":{"goals":[]}}"""))

        assertEquals(TargetLoad.FAILED, repository().load(TARGET) { _, _ -> true })
    }

    @Test
    fun `no server fails and keeps the cached target`() = runTest {
        keepTarget()
        server.close()

        assertEquals(TargetLoad.FAILED, repository().load(TARGET) { _, _ -> true })
        assertNotNull(repository().cached(TARGET))
    }

    @Test
    fun `a cache that cannot open still shows the answer and has no copy`() = runTest {
        server.enqueue(answer(200, fixture("getMyTarget")))
        val shut = rule.cache(openDatabase = { throw SQLiteCantOpenDatabaseException("unable to open database file") })
        var shown: TargetDetail? = null

        val result = succeeds {
            repository(shut).load(TARGET) { target, _ ->
                shown = target
                true
            }
        }

        assertEquals(TargetLoad.LOADED, result)
        assertEquals("1.0 launch", shown?.target?.name)
        assertNull(succeeds { repository(shut).cached(TARGET) })
    }

    @Test
    fun `a 404 says gone when the cache cannot open`() = runTest {
        server.enqueue(answer(404, """{"error":"Not found"}"""))
        val shut = rule.cache(openDatabase = { throw SQLiteCantOpenDatabaseException("unable to open database file") })

        val result = succeeds { repository(shut).load(TARGET) { _, _ -> error("a 404 shows nothing") } }

        assertEquals(TargetLoad.GONE, result)
    }

    @Test
    fun `a 404 the cache could not take keeps the old copy unread`() = runTest {
        keepTarget()
        var shut = true
        val reopened = rule.cache(openDatabase = {
            if (shut) throw SQLiteCantOpenDatabaseException("unable to open database file")
            StrideDatabase.build(rule.context, Cache.DATABASE_NAME)
        })
        server.enqueue(answer(404, """{"error":"Not found"}"""))
        assertEquals(TargetLoad.GONE, repository(reopened).load(TARGET) { _, _ -> true })

        shut = false

        assertNull(succeeds { repository(reopened).cached(TARGET) })
    }

    private suspend fun loaded(body: String): TargetDetail {
        server.enqueue(answer(200, body))
        var shown: TargetDetail? = null
        val load = repository().load(TARGET) { target, _ ->
            shown = target
            true
        }
        assertEquals(TargetLoad.LOADED, load)
        return requireNotNull(shown)
    }

    private suspend fun reasons(body: String): List<StallReason>? =
        loaded(body).risk?.stalled?.single()?.agents?.single()?.reasons

    private fun repository(cache: Cache = this.cache): TargetDetailRepository = TargetDetailRepository(
        api = client(),
        cache = cache,
        network = flowOf(true),
        clock = Clock.fixed(NOW, ZoneOffset.UTC)
    )

    private fun client(): StrideApi = ApiClient.create(
        baseUrl = server.url("/").toString(),
        version = AppVersion.of("1.2.3", 42),
        tokens = StoredTokens,
        update = update,
        cleanups = emptySet(),
        io = io
    )

    /** Keeps the fixture's target, as an earlier visit would have. */
    private suspend fun keepTarget() {
        cache.store(fixtures.getMyTarget(TARGET), CacheKey.target(TARGET), cache.epoch())
    }

    /** A signed-in pair that no request here refreshes. */
    private object StoredTokens : SessionTokens {
        override suspend fun read(): TokenPair = TokenPair("example-access", "example-refresh")

        @SessionWriter
        override suspend fun rotate(previous: TokenPair, next: TokenPair): Boolean = false

        @SessionWriter
        override suspend fun clear() = Unit
    }

    private companion object {
        const val TARGET = 3
        val NOW: Instant = Instant.parse("2026-12-11T10:00:00Z")
        const val STORE_URL = "https://play.google.com/store/apps/details?id=com.stridelikeaboss.app"
        const val UPDATE_REQUIRED = """{"error":"app_update_required","min_version":"9.0.0","store_url":"$STORE_URL"}"""

        fun answer(code: Int, body: String): MockResponse = MockResponse.Builder()
            .code(code)
            .addHeader("Content-Type", "application/json")
            .body(body)
            .build()

        fun fixture(operationId: String): String =
            checkNotNull(TargetDetailRepositoryTest::class.java.getResourceAsStream("/$operationId.json")) {
                "No shared fixture is named $operationId.json"
            }.use { stream -> stream.readBytes().decodeToString() }
    }
}
