package com.stridelikeaboss.feature.review

import com.stridelikeaboss.core.auth.ApprovalFailure
import com.stridelikeaboss.core.auth.ApprovalOutcome
import com.stridelikeaboss.core.auth.ApprovalPrompt
import com.stridelikeaboss.core.auth.ApprovalSigning
import com.stridelikeaboss.core.auth.SignInError
import com.stridelikeaboss.core.auth.SignInResult
import com.stridelikeaboss.core.data.ApprovalRefusal
import com.stridelikeaboss.core.data.ApproveAnswer
import com.stridelikeaboss.core.data.ApproveSend
import com.stridelikeaboss.core.data.ChallengeAnswer
import com.stridelikeaboss.core.data.ReviewConflict
import com.stridelikeaboss.core.data.ReviewOutcome
import java.time.OffsetDateTime
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** What one approval asks, signs and sends, and what the review screen is told of each answer. */
class ApproveFlowTest {
    private val source = FakeApprovalSource()
    private val signing = FakeApprovalSigning()
    private val flow = ApproveFlow({ source }, signing, CountingKeys())

    private suspend fun approve(): ApproveResult = flow.approve(REQUEST, PROMPT)

    private fun answers(answer: ApproveAnswer) {
        source.sends = listOf(ApproveSend.Answered(answer))
    }

    @Test
    fun `an approval asks a challenge for the version shown and sends it signed`() = runTest {
        assertEquals(ApproveResult.Approved, approve())

        assertEquals(listOf(FakeApprovalSource.Challenged(TASK, FINGERPRINT, REQUESTED_AT)), source.challenges)
        val sent = source.approvals.single()
        assertEquals(TASK, sent.approval.taskId)
        assertEquals(FakeApprovalSource.NONCE, sent.approval.nonce)
        assertEquals(FakeApprovalSource.SIGNATURE, sent.approval.signature)
        assertEquals(REQUESTED_AT, sent.requestedAt)
        assertEquals("key-1", sent.key)
        assertEquals(listOf(PROMPT), signing.prompts)
    }

    @Test
    fun `an approval forgets the review it approved`() = runTest {
        approve()

        assertEquals(listOf(TASK), source.forgotten)
    }

    @Test
    fun `a send that reaches no server is sent once more with the same key and body`() = runTest {
        source.sends = listOf(ApproveSend.Unreachable, ApproveSend.Answered(ApproveAnswer.Approved))

        assertEquals(ApproveResult.Approved, approve())

        val (first, second) = source.approvals
        assertEquals("key-1", second.key)
        assertEquals(first.key, second.key)
        assertTrue(first.approval === second.approval)
        assertEquals(1, source.challenges.size)
    }

    @Test
    fun `a resend that reaches no server either fails and is not sent a third time`() = runTest {
        source.sends = listOf(ApproveSend.Unreachable)

        assertEquals(ApproveResult.Problem(ApproveProblem.FAILED), approve())
        assertEquals(2, source.approvals.size)
        assertTrue(source.forgotten.isEmpty())
    }

    @Test
    fun `the next tap after a failure asks a new challenge and sends under a new key`() = runTest {
        answers(ApproveAnswer.Refused(ApprovalRefusal.FAILED))
        approve()
        answers(ApproveAnswer.Approved)

        approve()

        assertEquals(2, source.challenges.size)
        assertEquals(listOf("key-1", "key-2"), source.approvals.map { sent -> sent.key })
    }

    @Test
    fun `a review decided by someone else is forgotten`() = runTest {
        val decided = ReviewConflict.AlreadyDecided("Ana", ReviewOutcome.APPROVED, null)
        answers(ApproveAnswer.Conflict(decided))

        assertEquals(ApproveResult.Conflict(decided), approve())
        assertEquals(listOf(TASK), source.forgotten)
    }

    @Test
    fun `a resubmitted review is kept to reload`() = runTest {
        answers(ApproveAnswer.Conflict(ReviewConflict.Resubmitted))

        assertEquals(ApproveResult.Conflict(ReviewConflict.Resubmitted), approve())
        assertTrue(source.forgotten.isEmpty())
    }

    @Test
    fun `a review that is gone is forgotten`() = runTest {
        answers(ApproveAnswer.Gone)

        assertEquals(ApproveResult.Gone, approve())
        assertEquals(listOf(TASK), source.forgotten)
    }

    @Test
    fun `a change too large for the phone is kept`() = runTest {
        answers(ApproveAnswer.TooLarge)

        assertEquals(ApproveResult.TooLarge, approve())
        assertTrue(source.forgotten.isEmpty())
    }

    @Test
    fun `a plan refusal shows the plan notice`() = runTest {
        answers(ApproveAnswer.Refused(ApprovalRefusal.PLAN_REQUIRED))

        assertEquals(ApproveResult.PlanRequired, approve())
    }

    @Test
    fun `an expired challenge says so`() = runTest {
        answers(ApproveAnswer.Refused(ApprovalRefusal.EXPIRED))

        assertEquals(ApproveResult.Problem(ApproveProblem.EXPIRED), approve())
    }

    @Test
    fun `a rejected signature is refused`() = runTest {
        answers(ApproveAnswer.Refused(ApprovalRefusal.REFUSED))

        assertEquals(ApproveResult.Problem(ApproveProblem.REFUSED), approve())
    }

    @Test
    fun `a 403 is not allowed`() = runTest {
        answers(ApproveAnswer.Refused(ApprovalRefusal.NOT_ALLOWED))

        assertEquals(ApproveResult.Problem(ApproveProblem.NOT_ALLOWED), approve())
    }

    @Test
    fun `a 429 says to wait`() = runTest {
        answers(ApproveAnswer.Refused(ApprovalRefusal.RATE_LIMITED))

        assertEquals(ApproveResult.Problem(ApproveProblem.RATE_LIMITED), approve())
    }

    @Test
    fun `an answer the app has no word for is a failure`() = runTest {
        answers(ApproveAnswer.Refused(ApprovalRefusal.FAILED))

        assertEquals(ApproveResult.Problem(ApproveProblem.FAILED), approve())
    }

    @Test
    fun `a refused challenge ends the approval with nothing sent`() = runTest {
        source.challengeAnswer = { ChallengeAnswer.Refused(ApproveAnswer.Refused(ApprovalRefusal.PLAN_REQUIRED)) }

        assertEquals(ApproveResult.PlanRequired, approve())
        assertTrue(source.approvals.isEmpty())
    }

    @Test
    fun `a challenge refused as gone forgets the review`() = runTest {
        source.challengeAnswer = { ChallengeAnswer.Refused(ApproveAnswer.Gone) }

        assertEquals(ApproveResult.Gone, approve())
        assertEquals(listOf(TASK), source.forgotten)
    }

    @Test
    fun `a closed prompt sends nothing`() = runTest {
        signing.outcome = ApprovalOutcome.Cancelled

        assertEquals(ApproveResult.Cancelled, approve())
        assertTrue(source.approvals.isEmpty())
        assertTrue(source.forgotten.isEmpty())
    }

    @Test
    fun `a sign-in that fails is refused`() = runTest {
        signing.outcome = ApprovalOutcome.SignInFailed(SignInError.FAILED)

        assertEquals(ApproveResult.Problem(ApproveProblem.REFUSED), approve())
    }

    @Test
    fun `a key that needs a new sign-in is refused without leaving the review`() = runTest {
        var signedIn: SignInResult? = null
        val flow = ApproveFlow(
            { source },
            ApprovalSigning { _, signIn, _ ->
                signedIn = signIn()
                ApprovalOutcome.Failed(ApprovalFailure.KEY_UNUSABLE)
            },
            CountingKeys()
        )

        assertEquals(ApproveResult.Problem(ApproveProblem.REFUSED), flow.approve(REQUEST, PROMPT))
        assertEquals(SignInResult.Failed(SignInError.FAILED), signedIn)
    }

    @Test
    fun `a device with no screen lock says to set one`() = runTest {
        signing.outcome = ApprovalOutcome.Failed(ApprovalFailure.SCREEN_LOCK_NOT_SET)

        assertEquals(ApproveResult.Problem(ApproveProblem.SCREEN_LOCK_NOT_SET), approve())
    }

    @Test
    fun `a device with no biometric says to set one`() = runTest {
        signing.outcome = ApprovalOutcome.Failed(ApprovalFailure.BIOMETRIC_NOT_SET)

        assertEquals(ApproveResult.Problem(ApproveProblem.BIOMETRIC_NOT_SET), approve())
    }

    @Test
    fun `a locked out prompt says so`() = runTest {
        signing.outcome = ApprovalOutcome.Failed(ApprovalFailure.LOCKED_OUT)

        assertEquals(ApproveResult.Problem(ApproveProblem.LOCKED_OUT), approve())
    }

    @Test
    fun `an invalid challenge is a failure`() = runTest {
        signing.outcome = ApprovalOutcome.Failed(ApprovalFailure.INVALID_CHALLENGE)

        assertEquals(ApproveResult.Problem(ApproveProblem.FAILED), approve())
    }

    @Test
    fun `a signing failure is a failure`() = runTest {
        signing.outcome = ApprovalOutcome.Failed(ApprovalFailure.FAILED)

        assertEquals(ApproveResult.Problem(ApproveProblem.FAILED), approve())
    }

    private companion object {
        const val TASK = 2701
        const val FINGERPRINT = "3f9a1c0e6b2d4f8a"
        val REQUESTED_AT: OffsetDateTime = OffsetDateTime.parse("2026-12-11T09:30:00Z")
        val REQUEST = ApproveRequest(TASK, FINGERPRINT, REQUESTED_AT)
        val PROMPT = ApprovalPrompt("Approve W2701", "Add seat counts", "Confirm it is you.", "Cancel")
    }
}
