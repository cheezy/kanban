package com.stridelikeaboss.feature.review

import com.stridelikeaboss.core.auth.ApprovalChallenge
import com.stridelikeaboss.core.auth.ApprovalFailure
import com.stridelikeaboss.core.auth.ApprovalOutcome
import com.stridelikeaboss.core.auth.ApprovalPrompt
import com.stridelikeaboss.core.auth.ApprovalSigning
import com.stridelikeaboss.core.auth.SignInError
import com.stridelikeaboss.core.auth.SignInResult
import com.stridelikeaboss.core.auth.SignedApproval
import com.stridelikeaboss.core.data.ApprovalRefusal
import com.stridelikeaboss.core.data.ApprovalSource
import com.stridelikeaboss.core.data.ApproveAnswer
import com.stridelikeaboss.core.data.ApproveSend
import com.stridelikeaboss.core.data.ChallengeAnswer
import com.stridelikeaboss.core.data.ReviewConflict
import dagger.Lazy
import java.time.OffsetDateTime
import java.util.UUID
import javax.inject.Inject

/**
 * One approval: a new challenge for the version shown, the person's unlock of
 * the key, then the signed approval, sent again once with the same key and
 * body after a transport failure. A missing key is refused rather than signed
 * in again here, since a sign-in would leave the review.
 */
internal class ApproveFlow(
    private val source: Lazy<ApprovalSource>,
    private val signer: ApprovalSigning,
    private val newKey: () -> String
) {
    @Inject
    constructor(source: Lazy<ApprovalSource>, signer: ApprovalSigning) :
        this(source, signer, { UUID.randomUUID().toString() })

    suspend fun approve(request: ApproveRequest, prompt: ApprovalPrompt): ApproveResult {
        val outcome = try {
            signer.sign(prompt, signIn = { SignInResult.Failed(SignInError.FAILED) }) { challenge(request) }
        } catch (refused: ChallengeRefused) {
            return result(request.taskId, refused.answer)
        }
        return when (outcome) {
            is ApprovalOutcome.Signed -> send(outcome.approval, request)
            ApprovalOutcome.Cancelled -> ApproveResult.Cancelled
            is ApprovalOutcome.SignInFailed -> ApproveResult.Problem(ApproveProblem.REFUSED)
            is ApprovalOutcome.Failed -> ApproveResult.Problem(problem(outcome.reason))
        }
    }

    private suspend fun challenge(request: ApproveRequest): ApprovalChallenge =
        when (val answer = source.get().challenge(request.taskId, request.fingerprint, request.requestedAt)) {
            is ChallengeAnswer.Issued -> answer.challenge
            is ChallengeAnswer.Refused -> throw ChallengeRefused(answer.answer)
        }

    private suspend fun send(approval: SignedApproval, request: ApproveRequest): ApproveResult {
        val key = newKey()
        val first = source.get().approve(approval, request.requestedAt, key)
        val sent = if (first ==
            ApproveSend.Unreachable
        ) {
            source.get().approve(approval, request.requestedAt, key)
        } else {
            first
        }
        return when (sent) {
            is ApproveSend.Answered -> result(request.taskId, sent.answer)
            ApproveSend.Unreachable -> ApproveResult.Problem(ApproveProblem.FAILED)
        }
    }

    private suspend fun result(taskId: Int, answer: ApproveAnswer): ApproveResult = when (answer) {
        ApproveAnswer.Approved -> {
            source.get().forget(taskId)
            ApproveResult.Approved
        }

        is ApproveAnswer.Conflict -> {
            if (answer.conflict is ReviewConflict.AlreadyDecided) source.get().forget(taskId)
            ApproveResult.Conflict(answer.conflict)
        }

        ApproveAnswer.Gone -> {
            source.get().forget(taskId)
            ApproveResult.Gone
        }

        ApproveAnswer.TooLarge -> ApproveResult.TooLarge

        is ApproveAnswer.Refused -> refusal(answer.reason)
    }

    private fun refusal(reason: ApprovalRefusal): ApproveResult = when (reason) {
        ApprovalRefusal.PLAN_REQUIRED -> ApproveResult.PlanRequired
        ApprovalRefusal.EXPIRED -> ApproveResult.Problem(ApproveProblem.EXPIRED)
        ApprovalRefusal.REFUSED -> ApproveResult.Problem(ApproveProblem.REFUSED)
        ApprovalRefusal.NOT_ALLOWED -> ApproveResult.Problem(ApproveProblem.NOT_ALLOWED)
        ApprovalRefusal.RATE_LIMITED -> ApproveResult.Problem(ApproveProblem.RATE_LIMITED)
        ApprovalRefusal.FAILED -> ApproveResult.Problem(ApproveProblem.FAILED)
    }

    private fun problem(reason: ApprovalFailure): ApproveProblem = when (reason) {
        ApprovalFailure.SCREEN_LOCK_NOT_SET -> ApproveProblem.SCREEN_LOCK_NOT_SET
        ApprovalFailure.BIOMETRIC_NOT_SET -> ApproveProblem.BIOMETRIC_NOT_SET
        ApprovalFailure.LOCKED_OUT -> ApproveProblem.LOCKED_OUT
        ApprovalFailure.KEY_UNUSABLE -> ApproveProblem.REFUSED
        ApprovalFailure.INVALID_CHALLENGE, ApprovalFailure.FAILED -> ApproveProblem.FAILED
    }

    /** Carries a refused challenge out of the signer, which passes on what its challenge call throws. */
    private class ChallengeRefused(val answer: ApproveAnswer) : Exception()
}

/** The version of a review an approval is for. */
internal data class ApproveRequest(val taskId: Int, val fingerprint: String, val requestedAt: OffsetDateTime?)

/** How an approval ended, as the screen shows it. */
internal sealed interface ApproveResult {
    data object Approved : ApproveResult

    data object Cancelled : ApproveResult

    data class Conflict(val conflict: ReviewConflict) : ApproveResult

    data object Gone : ApproveResult

    data object TooLarge : ApproveResult

    data object PlanRequired : ApproveResult

    data class Problem(val problem: ApproveProblem) : ApproveResult
}
