package com.stridelikeaboss.core.data

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.auth.SessionTokens
import com.stridelikeaboss.core.auth.SessionWriter
import com.stridelikeaboss.core.auth.TokenPair
import com.stridelikeaboss.core.network.ApiClient
import com.stridelikeaboss.core.network.AppUpdateState
import com.stridelikeaboss.core.network.AppVersion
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
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Each answer the real client can give a promote to Ready, and what the board makes of it. */
@RunWith(AndroidJUnit4::class)
class BoardPromoteTest {
    @get:Rule
    internal val rule = CacheRule()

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
    fun `a promote gives the moved and already Ready counts`() = runTest {
        server.enqueue(answer(200, fixture("promoteMyBoardTasks")))

        assertEquals(PromoteResult.Moved(1, 1), promote())
    }

    @Test
    fun `a promote posts the chosen tasks with needs_review`() = runTest {
        server.enqueue(answer(200, fixture("promoteMyBoardTasks")))

        promote(needsReview = true)
        val request = server.takeRequest()
        assertEquals("POST", request.method)
        assertEquals("/api/me/boards/$BOARD/promote", request.url.encodedPath)
        assertEquals("""{"task_ids":[4812,4790],"goal_ids":null,"needs_review":true}""", request.body?.utf8())
    }

    @Test
    fun `a promote with the switch off sends needs_review false`() = runTest {
        server.enqueue(answer(200, fixture("promoteMyBoardTasks")))

        promote(needsReview = false)
        assertEquals(
            """{"task_ids":[4812,4790],"goal_ids":null,"needs_review":false}""",
            server.takeRequest().body?.utf8()
        )
    }

    @Test
    fun `a promote posts the picked goals in goal_ids beside the tasks`() = runTest {
        server.enqueue(answer(200, fixture("promoteMyBoardTasks")))

        promote(taskIds = listOf(4812), goalIds = listOf(901, 902))
        assertEquals(
            """{"task_ids":[4812],"goal_ids":[901,902],"needs_review":true}""",
            server.takeRequest().body?.utf8()
        )
    }

    @Test
    fun `a promote of goals alone sends task_ids as null`() = runTest {
        server.enqueue(answer(200, fixture("promoteMyBoardTasks")))

        promote(taskIds = emptyList(), goalIds = listOf(901))
        assertEquals(
            """{"task_ids":null,"goal_ids":[901],"needs_review":true}""",
            server.takeRequest().body?.utf8()
        )
    }

    @Test
    fun `a 422 on goal_ids says the goals come to more than 100 tasks`() = runTest {
        server.enqueue(answer(422, """{"errors":{"goal_ids":["come to more than 100 tasks"]}}"""))

        assertEquals(PromoteResult.GoalTooLarge, promote(goalIds = listOf(901)))
    }

    @Test
    fun `a 404 for a picked goal says it is gone`() = runTest {
        server.enqueue(answer(404, """{"error":"Not Found"}"""))

        assertEquals(PromoteResult.Gone, promote(taskIds = emptyList(), goalIds = listOf(901)))
    }

    @Test
    fun `a 422 not_promotable naming no tasks counts a goal among the chosen`() = runTest {
        server.enqueue(answer(422, """{"error":"not_promotable","message":"Not in Backlog."}"""))

        assertEquals(PromoteResult.NotPromotable(1), promote(taskIds = emptyList(), goalIds = listOf(901)))
    }

    @Test
    fun `a 422 not_promotable counts the tasks it names`() = runTest {
        server.enqueue(answer(422, """{"error":"not_promotable","message":"Not in Backlog.","task_ids":[4790]}"""))

        assertEquals(PromoteResult.NotPromotable(1), promote())
    }

    @Test
    fun `a 422 not_promotable naming no tasks counts every chosen task`() = runTest {
        server.enqueue(answer(422, """{"error":"not_promotable","message":"Not in Backlog."}"""))

        assertEquals(PromoteResult.NotPromotable(2), promote())
    }

    @Test
    fun `a 422 not_promotable with an empty list is a gone task`() = runTest {
        server.enqueue(answer(422, """{"error":"not_promotable","message":"Not in Backlog.","task_ids":[]}"""))

        assertEquals(PromoteResult.Gone, promote())
    }

    @Test
    fun `a 422 wip_limit_reached says Ready is full`() = runTest {
        server.enqueue(answer(422, """{"error":"wip_limit_reached","message":"Ready is full."}"""))

        assertEquals(PromoteResult.Full, promote())
    }

    @Test
    fun `a 422 no_ready_column says the board has no Ready`() = runTest {
        server.enqueue(answer(422, """{"error":"no_ready_column","message":"No Ready column."}"""))

        assertEquals(PromoteResult.NoReadyColumn, promote())
    }

    @Test
    fun `a 422 update_failed is a failure`() = runTest {
        server.enqueue(answer(422, """{"error":"update_failed","message":"The move failed."}"""))

        assertEquals(PromoteResult.Failed, promote())
    }

    @Test
    fun `a 422 of field errors is a failure`() = runTest {
        server.enqueue(answer(422, """{"errors":{"task_ids":["can't be blank"]}}"""))

        assertEquals(PromoteResult.Failed, promote())
    }

    @Test
    fun `a 422 whose body is not JSON is a failure`() = runTest {
        server.enqueue(answer(422, "{\"error\": \"wip_limit_reached\""))

        assertEquals(PromoteResult.Failed, promote())
    }

    @Test
    fun `a 409 says someone moved a task at the same time`() = runTest {
        server.enqueue(answer(409, """{"error":"conflict","message":"Try again."}"""))

        assertEquals(PromoteResult.Conflict, promote())
    }

    @Test
    fun `a 403 is forbidden`() = runTest {
        server.enqueue(answer(403, """{"error":"Forbidden"}"""))

        assertEquals(PromoteResult.Forbidden, promote())
    }

    @Test
    fun `a 403 whose body is not JSON is forbidden`() = runTest {
        server.enqueue(answer(403, "Forbidden"))

        assertEquals(PromoteResult.Forbidden, promote())
    }

    @Test
    fun `a 404 says a task or the board is gone`() = runTest {
        server.enqueue(answer(404, """{"error":"Not found"}"""))

        assertEquals(PromoteResult.Gone, promote())
    }

    @Test
    fun `any other 4xx is a failure`() = runTest {
        server.enqueue(answer(400, """{"error":"bad_request"}"""))

        assertEquals(PromoteResult.Failed, promote())
    }

    @Test
    fun `a 500 is a failure`() = runTest {
        server.enqueue(answer(500, """{"error":"Internal server error"}"""))

        assertEquals(PromoteResult.Failed, promote())
    }

    @Test
    fun `a promote answered with no body is a failure`() = runTest {
        server.enqueue(answer(200, ""))

        assertEquals(PromoteResult.Failed, promote())
    }

    @Test
    fun `a promote answered 426 is a failure and asks for the update`() = runTest {
        server.enqueue(answer(426, UPDATE_REQUIRED))

        assertEquals(PromoteResult.Failed, promote())
        assertEquals("link:$STORE_URL", update.required.value?.storeLink)
    }

    @Test
    fun `a promote whose sign-in cannot be refreshed is a failure`() = runTest {
        server.enqueue(answer(401, """{"error":"unauthorized"}"""))
        server.enqueue(answer(400, """{"error":"invalid_grant"}"""))

        assertEquals(PromoteResult.Failed, promote())
        assertEquals(2, server.requestCount)
    }

    private suspend fun promote(
        needsReview: Boolean = true,
        taskIds: List<Int> = listOf(4812, 4790),
        goalIds: List<Int> = emptyList()
    ): PromoteResult = repository().promote(BOARD, taskIds, goalIds, needsReview)

    private fun repository(): BoardRepository = BoardRepository(
        api = ApiClient.create(
            baseUrl = server.url("/").toString(),
            version = AppVersion.of("1.2.3", 42),
            tokens = StoredTokens,
            update = update,
            cleanups = emptySet(),
            io = io
        ),
        cache = rule.cache(),
        network = flowOf(true),
        clock = Clock.fixed(NOW, ZoneOffset.UTC)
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
        const val BOARD = 12
        val NOW: Instant = Instant.parse("2026-12-17T10:00:00Z")
        const val STORE_URL = "https://play.google.com/store/apps/details?id=com.stridelikeaboss.app"
        const val UPDATE_REQUIRED = """{"error":"app_update_required","min_version":"9.0.0","store_url":"$STORE_URL"}"""

        fun answer(code: Int, body: String): MockResponse = MockResponse.Builder()
            .code(code)
            .addHeader("Content-Type", "application/json")
            .body(body)
            .build()

        fun fixture(operationId: String): String =
            checkNotNull(BoardPromoteTest::class.java.getResourceAsStream("/$operationId.json")) {
                "No shared fixture is named $operationId.json"
            }.use { stream -> stream.readBytes().decodeToString() }
    }
}
