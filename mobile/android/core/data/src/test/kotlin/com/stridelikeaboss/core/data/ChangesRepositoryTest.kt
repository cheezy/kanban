package com.stridelikeaboss.core.data

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.auth.SessionTokens
import com.stridelikeaboss.core.auth.SessionWriter
import com.stridelikeaboss.core.auth.TokenPair
import com.stridelikeaboss.core.network.ApiClient
import com.stridelikeaboss.core.network.AppUpdateState
import com.stridelikeaboss.core.network.AppVersion
import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import java.time.OffsetDateTime
import java.util.concurrent.Executors
import kotlinx.coroutines.ExecutorCoroutineDispatcher
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.test.runTest
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Each answer the real client can give a request for changes, and what the sheet is told. */
@RunWith(AndroidJUnit4::class)
class ChangesRepositoryTest {
    @get:Rule
    internal val rule = CacheRule()

    private val server = MockWebServer()
    private val update = AppUpdateState { url -> "link:$url" }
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
    fun `a request sends the notes and the review's time under its key`() = runTest {
        server.enqueue(answer(200, fixture("requestMyReviewChanges")))

        assertEquals(ChangesSend.Answered(ChangesAnswer.Requested), send())
        val request = server.takeRequest()
        assertEquals("POST", request.method)
        assertEquals("/api/me/reviews/$TASK/request_changes", request.url.encodedPath)
        assertEquals(KEY, request.headers["Idempotency-Key"])
        val body = JSONObject(requireNotNull(request.body).utf8())
        assertEquals(NOTES, body.getString("notes"))
        assertTrue(body.getString("review_requested_at").startsWith("2026-11-18T09:30"))
    }

    @Test
    fun `a request answered with no body is a failure`() = runTest {
        server.enqueue(answer(200, ""))

        assertEquals(refused(ChangesRefusal.FAILED), send())
    }

    @Test
    fun `a request whose sign-in cannot be refreshed is a failure and is not sent again`() = runTest {
        server.enqueue(answer(401, """{"error":"unauthorized"}"""))
        server.enqueue(answer(400, """{"error":"invalid_grant"}"""))

        assertEquals(refused(ChangesRefusal.FAILED), send())
        assertEquals(2, server.requestCount)
    }

    @Test
    fun `a request that reaches no server may be sent again`() = runTest {
        val changes = changes()
        server.close()

        assertEquals(ChangesSend.Unreachable, send(changes))
    }

    @Test
    fun `a 403 for the plan shows the plan notice`() = runTest {
        server.enqueue(answer(403, """{"error":"plan_required","message":"Upgrade."}"""))

        assertEquals(refused(ChangesRefusal.PLAN_REQUIRED), send())
    }

    @Test
    fun `any other 403 is not allowed`() = runTest {
        server.enqueue(answer(403, """{"error":"forbidden"}"""))

        assertEquals(refused(ChangesRefusal.NOT_ALLOWED), send())
    }

    @Test
    fun `a 403 whose body is not JSON is not allowed`() = runTest {
        server.enqueue(answer(403, """{"error":"plan_required""""))

        assertEquals(refused(ChangesRefusal.NOT_ALLOWED), send())
    }

    @Test
    fun `a 400 is a failure`() = runTest {
        server.enqueue(answer(400, """{"error":"bad_request"}"""))

        assertEquals(refused(ChangesRefusal.FAILED), send())
    }

    @Test
    fun `a 404 says the review is gone`() = runTest {
        server.enqueue(answer(404, """{"error":"Not found"}"""))

        assertEquals(ChangesSend.Answered(ChangesAnswer.Gone), send())
    }

    @Test
    fun `a 409 already decided names who decided`() = runTest {
        server.enqueue(answer(409, conflict("already_decided", "approved", "Sam Rivera")))

        assertEquals(
            ChangesSend.Answered(
                ChangesAnswer.Conflict(ReviewConflict.AlreadyDecided("Sam Rivera", ReviewOutcome.APPROVED, null))
            ),
            send()
        )
    }

    @Test
    fun `a 409 for a resubmitted review asks to reload`() = runTest {
        server.enqueue(answer(409, conflict("edited", "pending", null)))

        assertEquals(ChangesSend.Answered(ChangesAnswer.Conflict(ReviewConflict.Resubmitted)), send())
    }

    @Test
    fun `a 409 that names no review conflict is a failure`() = runTest {
        server.enqueue(answer(409, """{"error":"conflict"}"""))

        assertEquals(refused(ChangesRefusal.FAILED), send())
    }

    @Test
    fun `a 422 refuses the notes`() = runTest {
        server.enqueue(answer(422, """{"errors":{"notes":["can't be blank"]}}"""))

        assertEquals(refused(ChangesRefusal.NOTES_REFUSED), send())
    }

    @Test
    fun `a 429 says to wait`() = runTest {
        server.enqueue(answer(429, """{"error":"rate_limited"}"""))

        assertEquals(refused(ChangesRefusal.RATE_LIMITED), send())
    }

    @Test
    fun `a 500 is a failure and is not sent again`() = runTest {
        server.enqueue(answer(500, """{"error":"internal"}"""))

        assertEquals(refused(ChangesRefusal.FAILED), send())
        assertEquals(1, server.requestCount)
    }

    @Test
    fun `forgetting a review removes its cached copy`() = runTest {
        val fixtures = FixtureStrideApi()
        val epoch = cache.epoch()
        cache.store(fixtures.getMyReview(TASK), CacheKey.review(TASK), epoch)

        changes().forget(TASK)

        assertNull(succeeds { cache.cached(CacheKey.review(TASK)) })
    }

    private fun changes(): ChangesSource = changesSource(
        ApiClient.create(
            baseUrl = server.url("/").toString(),
            version = AppVersion.of("1.2.3", 42),
            tokens = StoredTokens,
            update = update,
            cleanups = emptySet(),
            io = io
        ),
        cache
    )

    private suspend fun send(changes: ChangesSource = changes()): ChangesSend =
        changes.requestChanges(TASK, REQUESTED_AT, NOTES, KEY)

    private fun refused(reason: ChangesRefusal): ChangesSend = ChangesSend.Answered(ChangesAnswer.Refused(reason))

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
        const val NOTES = "Cover the empty board in the test."
        const val KEY = "example-idempotency-key"
        val REQUESTED_AT: OffsetDateTime = OffsetDateTime.parse("2026-11-18T09:30:00Z")

        fun answer(code: Int, body: String): MockResponse = MockResponse.Builder()
            .code(code)
            .addHeader("Content-Type", "application/json")
            .body(body)
            .build()

        fun fixture(operationId: String): String =
            checkNotNull(ChangesRepositoryTest::class.java.getResourceAsStream("/$operationId.json")) {
                "No shared fixture is named $operationId.json"
            }.use { stream -> stream.readBytes().decodeToString() }

        fun conflict(error: String, status: String?, by: String?): String {
            fun json(value: String?): String = value?.let { "\"$it\"" } ?: "null"
            return """{"error":"$error","message":"Changed.","review":{"task_id":$TASK,"identifier":"W101",""" +
                """"review_status":${json(status)},"review_requested_at":null,"reviewed_at":null,""" +
                """"reviewed_by":${json(by)}}}"""
        }
    }
}
