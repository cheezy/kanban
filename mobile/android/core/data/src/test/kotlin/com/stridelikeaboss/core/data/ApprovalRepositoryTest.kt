package com.stridelikeaboss.core.data

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.auth.SessionTokens
import com.stridelikeaboss.core.auth.SessionWriter
import com.stridelikeaboss.core.auth.SignedApproval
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

/** Each answer the real client can give the challenge and the approval, and what the review screen is told. */
@RunWith(AndroidJUnit4::class)
class ApprovalRepositoryTest {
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
    fun `a challenge is asked for the review the person read and keeps the server's values`() = runTest {
        server.enqueue(answer(200, fixture("createMyReviewApprovalChallenge")))

        val answer = approvals().challenge(TASK, FINGERPRINT, REQUESTED_AT)

        val challenge = (answer as ChallengeAnswer.Issued).challenge
        assertEquals("EXAMPLE-approval-nonce-for-previews-only", challenge.nonce)
        assertEquals(TASK, challenge.taskId)
        assertEquals("2026-11-18T09:30:00Z", challenge.reviewRequestedAt)
        assertEquals("approve", challenge.decision)
        assertEquals("stride-approval-v1", challenge.signingVersion)
        val request = server.takeRequest()
        assertEquals("POST", request.method)
        assertEquals("/api/me/reviews/$TASK/approval_challenge", request.url.encodedPath)
        val body = JSONObject(requireNotNull(request.body).utf8())
        assertEquals(FINGERPRINT, body.getString("review_fingerprint"))
        assertTrue(body.getString("review_requested_at").startsWith("2026-11-18T09:30"))
    }

    @Test
    fun `a challenge names only the version of the review, never the kind of device`() = runTest {
        server.enqueue(answer(200, fixture("createMyReviewApprovalChallenge")))

        approvals().challenge(TASK, FINGERPRINT, REQUESTED_AT)

        assertEquals(setOf("review_fingerprint", "review_requested_at"), sentKeys())
    }

    @Test
    fun `an approval sends the signature and what it signed, never the kind of device`() = runTest {
        server.enqueue(answer(200, fixture("approveMyReview")))

        send()

        assertEquals(setOf("nonce", "signature", "review_requested_at"), sentKeys())
    }

    /** The names in the JSON body the server got. */
    private fun sentKeys(): Set<String> =
        JSONObject(requireNotNull(server.takeRequest().body).utf8()).keys().asSequence().toSet()

    @Test
    fun `a challenge refused for an edited review asks to reload`() = runTest {
        server.enqueue(answer(409, conflict("edited", "pending", null, null)))

        assertEquals(
            ChallengeAnswer.Refused(ApproveAnswer.Conflict(ReviewConflict.Resubmitted)),
            approvals().challenge(TASK, FINGERPRINT, REQUESTED_AT)
        )
    }

    @Test
    fun `a challenge refused for the plan shows the plan notice`() = runTest {
        server.enqueue(answer(403, """{"error":"plan_required","message":"Upgrade."}"""))

        assertEquals(
            ChallengeAnswer.Refused(ApproveAnswer.Refused(ApprovalRefusal.PLAN_REQUIRED)),
            approvals().challenge(TASK, FINGERPRINT, REQUESTED_AT)
        )
    }

    @Test
    fun `a challenge answered with no body is a failure`() = runTest {
        server.enqueue(answer(200, ""))

        assertEquals(
            ChallengeAnswer.Refused(ApproveAnswer.Refused(ApprovalRefusal.FAILED)),
            approvals().challenge(TASK, FINGERPRINT, REQUESTED_AT)
        )
    }

    @Test
    fun `a challenge whose sign-in cannot be refreshed is a failure`() = runTest {
        server.enqueue(answer(401, """{"error":"unauthorized"}"""))
        server.enqueue(answer(400, """{"error":"invalid_grant"}"""))

        assertEquals(
            ChallengeAnswer.Refused(ApproveAnswer.Refused(ApprovalRefusal.FAILED)),
            approvals().challenge(TASK, FINGERPRINT, REQUESTED_AT)
        )
        assertEquals(2, server.requestCount)
    }

    @Test
    fun `an approval whose sign-in cannot be refreshed is a failure and is not sent again`() = runTest {
        server.enqueue(answer(401, """{"error":"unauthorized"}"""))
        server.enqueue(answer(400, """{"error":"invalid_grant"}"""))

        assertEquals(refused(ApprovalRefusal.FAILED), send())
        assertEquals(2, server.requestCount)
    }

    @Test
    fun `an approval sends the signed challenge under its key`() = runTest {
        server.enqueue(answer(200, fixture("approveMyReview")))

        assertEquals(ApproveSend.Answered(ApproveAnswer.Approved), send())
        val request = server.takeRequest()
        assertEquals("POST", request.method)
        assertEquals("/api/me/reviews/$TASK/approve", request.url.encodedPath)
        assertEquals(KEY, request.headers["Idempotency-Key"])
        val body = JSONObject(requireNotNull(request.body).utf8())
        assertEquals(NONCE, body.getString("nonce"))
        assertEquals(SIGNATURE, body.getString("signature"))
    }

    @Test
    fun `an approval answered with no body is a failure`() = runTest {
        server.enqueue(answer(200, ""))

        assertEquals(ApproveSend.Answered(ApproveAnswer.Refused(ApprovalRefusal.FAILED)), send())
    }

    @Test
    fun `an approval that reaches no server may be sent again`() = runTest {
        val approvals = approvals()
        server.close()

        assertEquals(ApproveSend.Unreachable, send(approvals))
    }

    @Test
    fun `a 403 for the plan shows the plan notice`() = runTest {
        server.enqueue(answer(403, """{"error":"plan_required","message":"Upgrade."}"""))

        assertEquals(refused(ApprovalRefusal.PLAN_REQUIRED), send())
    }

    @Test
    fun `any other 403 is not allowed`() = runTest {
        server.enqueue(answer(403, """{"error":"forbidden"}"""))

        assertEquals(refused(ApprovalRefusal.NOT_ALLOWED), send())
    }

    @Test
    fun `a 403 whose body is not JSON is not allowed`() = runTest {
        server.enqueue(answer(403, """{"error":"plan_required""""))

        assertEquals(refused(ApprovalRefusal.NOT_ALLOWED), send())
    }

    @Test
    fun `a status the contract names for no refusal is a failure`() = runTest {
        server.enqueue(answer(400, """{"error":"bad_request"}"""))

        assertEquals(refused(ApprovalRefusal.FAILED), send())
    }

    @Test
    fun `a 404 says the review is gone`() = runTest {
        server.enqueue(answer(404, """{"error":"Not found"}"""))

        assertEquals(ApproveSend.Answered(ApproveAnswer.Gone), send())
    }

    @Test
    fun `a 409 already decided names who decided`() = runTest {
        server.enqueue(answer(409, conflict("already_decided", "approved", "Sam Rivera", null)))

        assertEquals(
            ApproveSend.Answered(
                ApproveAnswer.Conflict(ReviewConflict.AlreadyDecided("Sam Rivera", ReviewOutcome.APPROVED, null))
            ),
            send()
        )
    }

    @Test
    fun `a 409 that names no review conflict is a failure`() = runTest {
        server.enqueue(answer(409, """{"error":"conflict"}"""))

        assertEquals(refused(ApprovalRefusal.FAILED), send())
    }

    @Test
    fun `a 422 too large for the phone shows the large guard`() = runTest {
        server.enqueue(answer(422, """{"error":"too_large_for_phone","message":"Too large."}"""))

        assertEquals(ApproveSend.Answered(ApproveAnswer.TooLarge), send())
    }

    @Test
    fun `an expired challenge says to try again`() = runTest {
        server.enqueue(answer(422, rejected("expired")))

        assertEquals(refused(ApprovalRefusal.EXPIRED), send())
    }

    @Test
    fun `a reused challenge says to try again`() = runTest {
        server.enqueue(answer(422, rejected("reused")))

        assertEquals(refused(ApprovalRefusal.EXPIRED), send())
    }

    @Test
    fun `an invalid signature is refused`() = runTest {
        server.enqueue(answer(422, rejected("invalid")))

        assertEquals(refused(ApprovalRefusal.REFUSED), send())
    }

    @Test
    fun `a missing key is refused`() = runTest {
        server.enqueue(answer(422, rejected("missing")))

        assertEquals(refused(ApprovalRefusal.REFUSED), send())
    }

    @Test
    fun `any other 422 is a failure`() = runTest {
        server.enqueue(answer(422, """{"error":"invalid"}"""))

        assertEquals(refused(ApprovalRefusal.FAILED), send())
    }

    @Test
    fun `a 429 says to wait`() = runTest {
        server.enqueue(answer(429, """{"error":"rate_limited"}"""))

        assertEquals(refused(ApprovalRefusal.RATE_LIMITED), send())
    }

    @Test
    fun `a 500 is a failure and is not sent again`() = runTest {
        server.enqueue(answer(500, """{"error":"internal"}"""))

        assertEquals(refused(ApprovalRefusal.FAILED), send())
        assertEquals(1, server.requestCount)
    }

    @Test
    fun `forgetting a review removes its cached copy`() = runTest {
        val fixtures = FixtureStrideApi()
        val epoch = cache.epoch()
        cache.store(fixtures.getMyReview(TASK), CacheKey.review(TASK), epoch)

        approvals().forget(TASK)

        assertNull(succeeds { cache.cached(CacheKey.review(TASK)) })
    }

    private fun approvals(): ApprovalSource = ApprovalRepository.create(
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

    private suspend fun send(approvals: ApprovalSource = approvals()): ApproveSend =
        approvals.approve(SignedApproval(TASK, NONCE, "2026-11-18T09:30:00Z", SIGNATURE), REQUESTED_AT, KEY)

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
        const val FINGERPRINT = "3f9a1c0e6b2d4f8a"
        const val NONCE = "example-nonce"
        const val SIGNATURE = "example-signature"
        const val KEY = "example-idempotency-key"
        val REQUESTED_AT: OffsetDateTime = OffsetDateTime.parse("2026-11-18T09:30:00Z")

        fun refused(reason: ApprovalRefusal): ApproveSend = ApproveSend.Answered(ApproveAnswer.Refused(reason))

        fun rejected(reason: String): String =
            """{"error":"signature_rejected","reason":"$reason","message":"Rejected."}"""

        fun answer(code: Int, body: String): MockResponse = MockResponse.Builder()
            .code(code)
            .addHeader("Content-Type", "application/json")
            .body(body)
            .build()

        fun fixture(operationId: String): String =
            checkNotNull(ApprovalRepositoryTest::class.java.getResourceAsStream("/$operationId.json")) {
                "No shared fixture is named $operationId.json"
            }.use { stream -> stream.readBytes().decodeToString() }

        fun conflict(error: String, status: String?, by: String?, at: String?): String {
            fun json(value: String?): String = value?.let { "\"$it\"" } ?: "null"
            return """{"error":"$error","message":"Changed.","review":{"task_id":$TASK,"identifier":"W101",""" +
                """"review_status":${json(status)},"review_requested_at":null,"reviewed_at":${json(at)},""" +
                """"reviewed_by":${json(by)}}}"""
        }
    }
}
