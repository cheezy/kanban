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
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.test.runTest
import mockwebserver3.MockResponse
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
import org.junit.runner.RunWith

/** Each answer the real client can give `GET /api/me/tasks/:id`, what the screen gets, and what the cache keeps. */
@RunWith(AndroidJUnit4::class)
class TaskRepositoryTest {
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
    fun `a load maps the task the screen shows`() = runTest {
        server.enqueue(answer(200, fixture("getMyTask")))
        var shown: TaskDetail? = null

        val result = repository().load(TASK) { task, _ ->
            shown = task
            true
        }

        assertEquals(TaskLoad.Loaded, result)
        val task = requireNotNull(shown)
        assertEquals("W2701", task.identifier)
        assertEquals(55, task.boardId)
        assertEquals("high", task.priority)
        assertEquals("Ready", task.column)
        assertEquals("The table lists every member\nEach row shows the role", task.acceptanceCriteria)
        assertEquals(listOf(TaskKeyFile("lib/kanban_web/live/org_live/members.ex", "New table", 0)), task.keyFiles)
        assertEquals(listOf("Only organization admins see email addresses"), task.securityConsiderations)
        assertFalse(task.archived)
        assertFalse(task.hasMoreComments)
        assertEquals("/api/me/tasks/$TASK", server.takeRequest().url.encodedPath)
    }

    @Test
    fun `a load maps each comment with its author and time`() = runTest {
        server.enqueue(answer(200, fixture("getMyTask")))
        var shown: TaskDetail? = null

        repository().load(TASK) { task, _ ->
            shown = task
            true
        }

        val comment = requireNotNull(shown).comments.single()
        assertEquals("Sam Rivera", comment.author)
        assertNull(comment.agent)
        assertEquals(Instant.parse("2026-11-20T09:14:02Z"), comment.postedAt)
    }

    @Test
    fun `an archived task says so`() = runTest {
        server.enqueue(answer(200, fixture("getMyTask").replace("\"archived_at\": null", ARCHIVED)))
        var shown: TaskDetail? = null

        repository().load(TASK) { task, _ ->
            shown = task
            true
        }

        assertTrue(requireNotNull(shown).archived)
    }

    @Test
    fun `a task the screen showed is kept with its fetch time`() = runTest {
        server.enqueue(answer(200, fixture("getMyTask")))

        repository().load(TASK) { _, _ -> true }

        val kept = requireNotNull(repository().cached(TASK))
        assertEquals("W2701", kept.task.identifier)
        assertEquals(NOW, kept.fetchedAt)
    }

    @Test
    fun `a task the screen did not show is not kept`() = runTest {
        server.enqueue(answer(200, fixture("getMyTask")))

        repository().load(TASK) { _, _ -> false }

        assertNull(repository().cached(TASK))
    }

    @Test
    fun `a 404 forgets the cached task`() = runTest {
        keepTask()
        server.enqueue(answer(404, """{"error":"Not found"}"""))

        val result = repository().load(TASK) { _, _ -> error("a 404 shows nothing") }

        assertEquals(TaskLoad.Gone, result)
        assertNull(repository().cached(TASK))
    }

    @Test
    fun `a 403 fails and keeps the cached task`() = runTest {
        keepTask()
        server.enqueue(answer(403, """{"error":"forbidden"}"""))

        assertEquals(TaskLoad.Failed, repository().load(TASK) { _, _ -> true })
        assertNotNull(repository().cached(TASK))
    }

    @Test
    fun `a 400 fails`() = runTest {
        server.enqueue(answer(400, """{"error":"bad_request"}"""))

        assertEquals(TaskLoad.Failed, repository().load(TASK) { _, _ -> true })
    }

    @Test
    fun `a 406 fails`() = runTest {
        server.enqueue(answer(406, """{"error":"not_acceptable"}"""))

        assertEquals(TaskLoad.Failed, repository().load(TASK) { _, _ -> true })
    }

    @Test
    fun `a 429 fails`() = runTest {
        server.enqueue(answer(429, """{"error":"rate_limited"}"""))

        assertEquals(TaskLoad.Failed, repository().load(TASK) { _, _ -> true })
    }

    @Test
    fun `a 426 fails and asks for the update`() = runTest {
        server.enqueue(answer(426, UPDATE_REQUIRED))

        assertEquals(TaskLoad.Failed, repository().load(TASK) { _, _ -> true })
        assertEquals("link:$STORE_URL", update.required.value?.storeLink)
    }

    @Test
    fun `a load whose sign-in cannot be refreshed shows nothing and keeps no copy`() = runTest {
        server.enqueue(answer(401, """{"error":"unauthorized"}"""))
        server.enqueue(answer(400, """{"error":"invalid_grant"}"""))
        var shown = false
        val repository = repository()

        val load = repository.load(TASK) { _, _ ->
            shown = true
            true
        }

        assertEquals(TaskLoad.Failed, load)
        assertEquals(2, server.requestCount)
        assertFalse(shown)
        assertNull(repository.cached(TASK))
    }

    @Test
    fun `a 200 with no body fails`() = runTest {
        server.enqueue(answer(200, ""))

        assertEquals(TaskLoad.Failed, repository().load(TASK) { _, _ -> true })
    }

    @Test
    fun `a body missing a required field fails`() = runTest {
        server.enqueue(answer(200, """{"data":{"title":"Add the member table"}}"""))

        assertEquals(TaskLoad.Failed, repository().load(TASK) { _, _ -> true })
    }

    @Test
    fun `no server fails and keeps the cached task`() = runTest {
        keepTask()
        server.close()

        assertEquals(TaskLoad.Failed, repository().load(TASK) { _, _ -> true })
        assertNotNull(repository().cached(TASK))
    }

    @Test
    fun `a cache that cannot open still shows the answer and has no copy`() = runTest {
        server.enqueue(answer(200, fixture("getMyTask")))
        val shut = rule.cache(openDatabase = { throw SQLiteCantOpenDatabaseException("unable to open database file") })
        var shown: TaskDetail? = null

        val result = succeeds {
            repository(shut).load(TASK) { task, _ ->
                shown = task
                true
            }
        }

        assertEquals(TaskLoad.Loaded, result)
        assertEquals("W2701", shown?.identifier)
        assertNull(succeeds { repository(shut).cached(TASK) })
    }

    @Test
    fun `a 404 says gone when the cache cannot open`() = runTest {
        server.enqueue(answer(404, """{"error":"Not found"}"""))
        val shut = rule.cache(openDatabase = { throw SQLiteCantOpenDatabaseException("unable to open database file") })

        val result = succeeds { repository(shut).load(TASK) { _, _ -> error("a 404 shows nothing") } }

        assertEquals(TaskLoad.Gone, result)
    }

    private fun repository(cache: Cache = this.cache): TaskRepository = TaskRepository(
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

    /** Keeps the fixture's task, as an earlier visit would have. */
    private suspend fun keepTask() {
        cache.store(fixtures.getMyTask(TASK), CacheKey.task(TASK), cache.epoch())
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
        const val TASK = 4812
        val NOW: Instant = Instant.parse("2026-12-11T10:00:00Z")
        const val ARCHIVED = "\"archived_at\": \"2026-12-01T08:00:00Z\""
        const val STORE_URL = "https://play.google.com/store/apps/details?id=com.stridelikeaboss.app"
        const val UPDATE_REQUIRED = """{"error":"app_update_required","min_version":"9.0.0","store_url":"$STORE_URL"}"""

        fun answer(code: Int, body: String): MockResponse = MockResponse.Builder()
            .code(code)
            .addHeader("Content-Type", "application/json")
            .body(body)
            .build()

        fun fixture(operationId: String): String =
            checkNotNull(TaskRepositoryTest::class.java.getResourceAsStream("/$operationId.json")) {
                "No shared fixture is named $operationId.json"
            }.use { stream -> stream.readBytes().decodeToString() }
    }
}
