package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.auth.SessionTokens
import com.stridelikeaboss.core.auth.SessionWriter
import com.stridelikeaboss.core.auth.TokenPair
import com.stridelikeaboss.core.network.ApiClient
import com.stridelikeaboss.core.network.AppUpdateState
import com.stridelikeaboss.core.network.AppVersion
import java.time.Duration
import java.util.concurrent.Executors
import kotlinx.coroutines.ExecutorCoroutineDispatcher
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.test.runTest
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test

/** Each answer the real client can give a move, a reply or an attempt, and what the card makes of it. */
class TaskActionRepositoryTest {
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

    private fun actions(): TaskActions = TaskActionRepository.create(
        ApiClient.create(
            baseUrl = server.url("/").toString(),
            version = AppVersion.of("1.2.3", 42),
            tokens = StoredTokens,
            update = update,
            cleanups = emptySet(),
            io = io
        )
    )

    @Test
    fun `a move is done when the server moves the task`() = runTest {
        server.enqueue(answer(200, fixture("moveMyTaskToBacklog")))

        assertEquals(TaskActionOutcome.DONE, actions().moveToBacklog(4812))
        val request = server.takeRequest()
        assertEquals("POST", request.method)
        assertEquals("/api/me/tasks/4812/move_to_backlog", request.url.encodedPath)
    }

    @Test
    fun `a 409 says the task has moved`() = runTest {
        server.enqueue(answer(409, """{"error":"conflict","message":"The task changed."}"""))

        assertEquals(TaskActionOutcome.TASK_MOVED, actions().moveToBacklog(4812))
    }

    @Test
    fun `a 404 says the task has moved`() = runTest {
        server.enqueue(answer(404, """{"error":"Not found"}"""))

        assertEquals(TaskActionOutcome.TASK_MOVED, actions().moveToBacklog(4812))
    }

    @Test
    fun `a 422 not_movable says the task has moved`() = runTest {
        server.enqueue(answer(422, """{"error":"not_movable","message":"The task is in Done."}"""))

        assertEquals(TaskActionOutcome.TASK_MOVED, actions().moveToBacklog(4812))
    }

    @Test
    fun `a 422 wip_limit_reached says Backlog cannot take the task`() = runTest {
        server.enqueue(answer(422, """{"error":"wip_limit_reached","message":"Backlog is full."}"""))

        assertEquals(TaskActionOutcome.BACKLOG_UNAVAILABLE, actions().moveToBacklog(4812))
    }

    @Test
    fun `a 422 no_backlog_column says Backlog cannot take the task`() = runTest {
        server.enqueue(answer(422, """{"error":"no_backlog_column","message":"No Backlog."}"""))

        assertEquals(TaskActionOutcome.BACKLOG_UNAVAILABLE, actions().moveToBacklog(4812))
    }

    @Test
    fun `another 422 is a failure`() = runTest {
        server.enqueue(answer(422, """{"error":"move_failed","message":"The move failed."}"""))

        assertEquals(TaskActionOutcome.FAILED, actions().moveToBacklog(4812))
    }

    @Test
    fun `a 422 whose body is not JSON is a failure`() = runTest {
        server.enqueue(answer(422, "{\"error\": \"not_movable\""))

        assertEquals(TaskActionOutcome.FAILED, actions().moveToBacklog(4812))
    }

    @Test
    fun `a 403 is not allowed`() = runTest {
        server.enqueue(answer(403, """{"error":"forbidden"}"""))

        assertEquals(TaskActionOutcome.NOT_ALLOWED, actions().moveToBacklog(4812))
    }

    @Test
    fun `any other 4xx is a failure`() = runTest {
        server.enqueue(answer(400, """{"error":"bad_request"}"""))

        assertEquals(TaskActionOutcome.FAILED, actions().moveToBacklog(4812))
    }

    @Test
    fun `a 500 is a failure`() = runTest {
        server.enqueue(answer(500, """{"error":"Internal server error"}"""))

        assertEquals(TaskActionOutcome.FAILED, actions().moveToBacklog(4812))
    }

    @Test
    fun `a move answered with no body is a failure`() = runTest {
        server.enqueue(answer(200, ""))

        assertEquals(TaskActionOutcome.FAILED, actions().moveToBacklog(4812))
    }

    @Test
    fun `a move answered 426 is a failure and asks for the update`() = runTest {
        server.enqueue(answer(426, UPDATE_REQUIRED))

        assertEquals(TaskActionOutcome.FAILED, actions().moveToBacklog(4812))
        assertEquals("link:$STORE_URL", update.required.value?.storeLink)
    }

    @Test
    fun `a move whose sign-in cannot be refreshed is a failure`() = runTest {
        server.enqueue(answer(401, """{"error":"unauthorized"}"""))
        server.enqueue(answer(400, """{"error":"invalid_grant"}"""))

        assertEquals(TaskActionOutcome.FAILED, actions().moveToBacklog(4812))
        assertEquals(2, server.requestCount)
    }

    @Test
    fun `a reply posts its text as a comment`() = runTest {
        server.enqueue(answer(201, fixture("commentOnMyTask")))

        assertEquals(TaskActionOutcome.DONE, actions().reply(4812, "返信します 👍"))
        val request = server.takeRequest()
        assertEquals("POST", request.method)
        assertEquals("/api/me/tasks/4812/comments", request.url.encodedPath)
        assertEquals("""{"content":"返信します 👍"}""", request.body?.utf8())
    }

    @Test
    fun `a reply to a task that is gone says the task has moved`() = runTest {
        server.enqueue(answer(404, """{"error":"Not found"}"""))

        assertEquals(TaskActionOutcome.TASK_MOVED, actions().reply(4812, "Done"))
    }

    @Test
    fun `a reply the server forbids is not allowed`() = runTest {
        server.enqueue(answer(403, """{"error":"forbidden"}"""))

        assertEquals(TaskActionOutcome.NOT_ALLOWED, actions().reply(4812, "Done"))
    }

    @Test
    fun `a reply answered with no body is a failure`() = runTest {
        server.enqueue(answer(201, ""))

        assertEquals(TaskActionOutcome.FAILED, actions().reply(4812, "Done"))
    }

    @Test
    fun `a reply the server cannot take is a failure`() = runTest {
        server.enqueue(answer(422, """{"error":"invalid","message":"Content is too long."}"""))

        assertEquals(TaskActionOutcome.FAILED, actions().reply(4812, "Done"))
    }

    @Test
    fun `a reply answered 426 is a failure and asks for the update`() = runTest {
        server.enqueue(answer(426, UPDATE_REQUIRED))

        assertEquals(TaskActionOutcome.FAILED, actions().reply(4812, "Done"))
        assertEquals("link:$STORE_URL", update.required.value?.storeLink)
    }

    @Test
    fun `the attempt gives its exit code and duration`() = runTest {
        server.enqueue(answer(200, fixture("getMyGoalAfterGoal")))

        assertEquals(HookAttempt.Reported(1, Duration.ofSeconds(4)), actions().lastAttempt(4790))
        assertEquals("/api/me/goals/4790/after_goal", server.takeRequest().url.encodedPath)
    }

    @Test
    fun `an attempt with nothing reported has neither`() = runTest {
        server.enqueue(
            answer(
                200,
                """{"data":{"goal_id":4790,"identifier":"G88","status":null,"exit_code":null,""" +
                    """"duration_ms":null,"reported_at":null,"failed":false}}"""
            )
        )

        assertEquals(HookAttempt.Reported(null, null), actions().lastAttempt(4790))
    }

    @Test
    fun `an attempt the server refuses is unavailable`() = runTest {
        server.enqueue(answer(404, """{"error":"Not found"}"""))

        assertEquals(HookAttempt.Unavailable, actions().lastAttempt(4790))
    }

    @Test
    fun `an attempt answered with no body is unavailable`() = runTest {
        server.enqueue(answer(200, ""))

        assertEquals(HookAttempt.Unavailable, actions().lastAttempt(4790))
    }

    @Test
    fun `an attempt the server forbids is unavailable`() = runTest {
        server.enqueue(answer(403, """{"error":"forbidden"}"""))

        assertEquals(HookAttempt.Unavailable, actions().lastAttempt(4790))
    }

    @Test
    fun `an attempt answered 426 is unavailable and asks for the update`() = runTest {
        server.enqueue(answer(426, UPDATE_REQUIRED))

        assertEquals(HookAttempt.Unavailable, actions().lastAttempt(4790))
        assertEquals("link:$STORE_URL", update.required.value?.storeLink)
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
        const val STORE_URL = "https://play.google.com/store/apps/details?id=com.stridelikeaboss.app"
        const val UPDATE_REQUIRED = """{"error":"app_update_required","min_version":"9.0.0","store_url":"$STORE_URL"}"""

        fun answer(code: Int, body: String): MockResponse = MockResponse.Builder()
            .code(code)
            .addHeader("Content-Type", "application/json")
            .body(body)
            .build()

        /** The shared fixture core:network's debug build carries as a Java resource. */
        fun fixture(operationId: String): String =
            checkNotNull(TaskActionRepositoryTest::class.java.getResourceAsStream("/$operationId.json")) {
                "No shared fixture is named $operationId.json"
            }.use { stream -> stream.readBytes().decodeToString() }
    }
}
