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

/** The answers the real client can give `GET /api/me/goals/:id`, what the screen gets, and what the cache keeps. */
@RunWith(AndroidJUnit4::class)
class GoalDetailRepositoryTest {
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
    fun `a load asks for the goal and maps its header`() = runTest {
        val goal = loaded(fixture())

        val header = GoalDetail(
            id = 4790,
            identifier = "G88",
            title = "Ship the Stride app",
            boardId = 12,
            board = "Mobile",
            target = "1.0 launch",
            counts = AgentGoalCounts(total = 9, completed = 4, doing = 2, review = 1, blocked = 0),
            agents = listOf("Claude"),
            archivedDone = 2,
            tasks = goal.tasks
        )
        assertEquals(header, goal)
        assertEquals("/api/me/goals/$GOAL", server.takeRequest().url.encodedPath)
    }

    @Test
    fun `a load maps the tasks of the five columns`() = runTest {
        val task = GoalTask(
            id = 4801,
            identifier = "W2762",
            title = "Add the goals routes",
            reviewable = false,
            agent = "Claude",
            inColumnSince = Instant.parse("2026-11-20T08:02:11Z")
        )

        val tasks = loaded(fixture()).tasks

        assertEquals(BoardColumn.entries.toSet(), tasks.keys)
        assertEquals(listOf(task), tasks[BoardColumn.DOING])
        assertEquals(listOf(task), tasks.values.flatten())
    }

    @Test
    fun `a task the person may decide is reviewable`() = runTest {
        val body = fixture()
            .replace("\"needs_review\": false", "\"needs_review\": true")
            .replace("\"reviewable\": false", "\"reviewable\": true")

        assertEquals(true, task(body).reviewable)
    }

    @Test
    fun `a review someone else decides is not reviewable`() = runTest {
        val body = fixture().replace("\"needs_review\": false", "\"needs_review\": true")

        assertEquals(false, task(body).reviewable)
    }

    @Test
    fun `a task that needs no review is not reviewable`() = runTest {
        val body = fixture().replace("\"reviewable\": false", "\"reviewable\": true")

        assertEquals(false, task(body).reviewable)
    }

    @Test
    fun `a task with no agent has none`() = runTest {
        assertNull(task(fixture().replace("\"agent\": \"Claude\"", "\"agent\": null")).agent)
    }

    @Test
    fun `a task with a blank agent name has none`() = runTest {
        assertNull(task(fixture().replace("\"agent\": \"Claude\"", "\"agent\": \" \"")).agent)
    }

    @Test
    fun `a blank name among the goal's agents is left out`() = runTest {
        val body = fixture().replaceFirst("\"Claude\"", "\" \", \"Codex\"")

        assertEquals(listOf("Codex"), loaded(body).agents)
    }

    @Test
    fun `a goal in no target has none`() = runTest {
        val body = fixture().replace(Regex("\"target\": \\{[^}]*\\}"), "\"target\": null")

        assertNull(loaded(body).target)
    }

    @Test
    fun `an archived count below 0 reads as 0`() = runTest {
        assertEquals(0, loaded(fixture().replace("\"archived_done\": 2", "\"archived_done\": -2")).archivedDone)
    }

    @Test
    fun `a column this app does not know is left out`() = runTest {
        val tasks = loaded(fixture().replace("\"status\": \"backlog\"", "\"status\": \"icebox\"")).tasks

        assertEquals(BoardColumn.entries.toSet() - BoardColumn.BACKLOG, tasks.keys)
    }

    @Test
    fun `the network state comes from the device`() = runTest {
        assertEquals(true, repository().online().first())
    }

    @Test
    fun `a goal the screen showed is kept with its fetch time`() = runTest {
        server.enqueue(answer(200, fixture()))

        repository().load(GOAL) { _, _ -> true }

        val kept = requireNotNull(repository().cached(GOAL))
        assertEquals("Ship the Stride app", kept.detail.title)
        assertEquals(NOW, kept.fetchedAt)
    }

    @Test
    fun `a goal the screen did not show is not kept`() = runTest {
        server.enqueue(answer(200, fixture()))

        repository().load(GOAL) { _, _ -> false }

        assertNull(repository().cached(GOAL))
    }

    @Test
    fun `a 404 forgets the cached goal`() = runTest {
        keepGoal()
        server.enqueue(answer(404, """{"error":"Not found"}"""))

        val result = repository().load(GOAL) { _, _ -> error("a 404 shows nothing") }

        assertEquals(GoalLoad.GONE, result)
        assertNull(repository().cached(GOAL))
    }

    @Test
    fun `a goal archived after it was kept is gone at the next load`() = runTest {
        server.enqueue(answer(200, fixture()))
        server.enqueue(answer(404, """{"error":"Not found"}"""))
        val repository = repository()
        repository.load(GOAL) { _, _ -> true }

        assertEquals(GoalLoad.GONE, repository.load(GOAL) { _, _ -> error("a 404 shows nothing") })
        assertNull(repository.cached(GOAL))
    }

    @Test
    fun `a 403 fails and keeps the cached goal`() = runTest {
        keepGoal()
        server.enqueue(answer(403, """{"error":"forbidden"}"""))

        assertEquals(GoalLoad.FAILED, repository().load(GOAL) { _, _ -> true })
        assertNotNull(repository().cached(GOAL))
    }

    @Test
    fun `a 400 fails`() = runTest {
        server.enqueue(answer(400, """{"error":"bad_request"}"""))

        assertEquals(GoalLoad.FAILED, repository().load(GOAL) { _, _ -> true })
    }

    @Test
    fun `a 406 fails`() = runTest {
        server.enqueue(answer(406, """{"error":"not_acceptable"}"""))

        assertEquals(GoalLoad.FAILED, repository().load(GOAL) { _, _ -> true })
    }

    @Test
    fun `a 429 fails`() = runTest {
        server.enqueue(answer(429, """{"error":"rate_limited"}"""))

        assertEquals(GoalLoad.FAILED, repository().load(GOAL) { _, _ -> true })
    }

    @Test
    fun `a 426 fails and asks for the update`() = runTest {
        server.enqueue(answer(426, UPDATE_REQUIRED))

        assertEquals(GoalLoad.FAILED, repository().load(GOAL) { _, _ -> true })
        assertEquals("link:$STORE_URL", update.required.value?.storeLink)
    }

    @Test
    fun `a load whose sign-in cannot be refreshed shows nothing and keeps no copy`() = runTest {
        server.enqueue(answer(401, """{"error":"unauthorized"}"""))
        server.enqueue(answer(400, """{"error":"invalid_grant"}"""))
        var shown = false
        val repository = repository()

        val load = repository.load(GOAL) { _, _ ->
            shown = true
            true
        }

        assertEquals(GoalLoad.FAILED, load)
        assertEquals(2, server.requestCount)
        assertFalse(shown)
        assertNull(repository.cached(GOAL))
    }

    @Test
    fun `a 200 with no body fails`() = runTest {
        server.enqueue(answer(200, ""))

        assertEquals(GoalLoad.FAILED, repository().load(GOAL) { _, _ -> true })
    }

    @Test
    fun `a body missing a required field fails`() = runTest {
        server.enqueue(answer(200, """{"data":{"groups":[]}}"""))

        assertEquals(GoalLoad.FAILED, repository().load(GOAL) { _, _ -> true })
    }

    @Test
    fun `no server fails and keeps the cached goal`() = runTest {
        keepGoal()
        server.close()

        assertEquals(GoalLoad.FAILED, repository().load(GOAL) { _, _ -> true })
        assertNotNull(repository().cached(GOAL))
    }

    @Test
    fun `a cache that cannot open still shows the answer and has no copy`() = runTest {
        server.enqueue(answer(200, fixture()))
        val shut = rule.cache(openDatabase = { throw SQLiteCantOpenDatabaseException("unable to open database file") })
        var shown: GoalDetail? = null

        val result = succeeds {
            repository(shut).load(GOAL) { goal, _ ->
                shown = goal
                true
            }
        }

        assertEquals(GoalLoad.LOADED, result)
        assertEquals("Ship the Stride app", shown?.title)
        assertNull(succeeds { repository(shut).cached(GOAL) })
    }

    @Test
    fun `a 404 says gone when the cache cannot open`() = runTest {
        server.enqueue(answer(404, """{"error":"Not found"}"""))
        val shut = rule.cache(openDatabase = { throw SQLiteCantOpenDatabaseException("unable to open database file") })

        val result = succeeds { repository(shut).load(GOAL) { _, _ -> error("a 404 shows nothing") } }

        assertEquals(GoalLoad.GONE, result)
    }

    @Test
    fun `a 404 the cache could not take keeps the old copy unread`() = runTest {
        keepGoal()
        var shut = true
        val reopened = rule.cache(openDatabase = {
            if (shut) throw SQLiteCantOpenDatabaseException("unable to open database file")
            StrideDatabase.build(rule.context, Cache.DATABASE_NAME)
        })
        server.enqueue(answer(404, """{"error":"Not found"}"""))
        assertEquals(GoalLoad.GONE, repository(reopened).load(GOAL) { _, _ -> true })

        shut = false

        assertNull(succeeds { repository(reopened).cached(GOAL) })
    }

    private suspend fun loaded(body: String): GoalDetail {
        server.enqueue(answer(200, body))
        var shown: GoalDetail? = null
        val load = repository().load(GOAL) { goal, _ ->
            shown = goal
            true
        }
        assertEquals(GoalLoad.LOADED, load)
        return requireNotNull(shown)
    }

    /** The fixture's one task as [body] has it. */
    private suspend fun task(body: String): GoalTask = loaded(body).tasks.values.flatten().single()

    private fun repository(cache: Cache = this.cache): GoalDetailRepository = GoalDetailRepository(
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

    /** Keeps the fixture's goal, as an earlier visit would have. */
    private suspend fun keepGoal() {
        cache.store(fixtures.getMyGoal(GOAL), CacheKey.goal(GOAL), cache.epoch())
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
        const val GOAL = 4790
        val NOW: Instant = Instant.parse("2026-12-11T10:00:00Z")
        const val STORE_URL = "https://play.google.com/store/apps/details?id=com.stridelikeaboss.app"
        const val UPDATE_REQUIRED = """{"error":"app_update_required","min_version":"9.0.0","store_url":"$STORE_URL"}"""

        fun answer(code: Int, body: String): MockResponse = MockResponse.Builder()
            .code(code)
            .addHeader("Content-Type", "application/json")
            .body(body)
            .build()

        fun fixture(): String =
            checkNotNull(GoalDetailRepositoryTest::class.java.getResourceAsStream("/getMyGoal.json")) {
                "No shared fixture is named getMyGoal.json"
            }.use { stream -> stream.readBytes().decodeToString() }
    }
}
