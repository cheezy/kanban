package com.stridelikeaboss.app.review

import com.stridelikeaboss.core.auth.ApprovalChallenge
import com.stridelikeaboss.core.auth.ApprovalOutcome
import com.stridelikeaboss.core.auth.ApprovalPrompt
import com.stridelikeaboss.core.auth.ApprovalSigning
import com.stridelikeaboss.core.auth.SignInResult
import com.stridelikeaboss.core.auth.SignedApproval
import com.stridelikeaboss.core.data.ApprovalSource
import com.stridelikeaboss.core.data.ApproveAnswer
import com.stridelikeaboss.core.data.ApproveSend
import com.stridelikeaboss.core.data.ChallengeAnswer
import com.stridelikeaboss.core.data.ChangesAnswer
import com.stridelikeaboss.core.data.ChangesSend
import com.stridelikeaboss.core.data.ChangesSource
import java.time.OffsetDateTime
import kotlinx.coroutines.yield

/**
 * A debug build's decisions for a stub sign-in: the challenge is issued, the
 * signature is no signature and the approval or the request for changes is
 * made, so a stub launch shows its toast with no prompt, no key and nothing sent.
 */
internal object StubApproval : ApprovalSource, ApprovalSigning, ChangesSource {
    override suspend fun requestChanges(
        taskId: Int,
        reviewRequestedAt: OffsetDateTime?,
        notes: String,
        idempotencyKey: String
    ): ChangesSend = ChangesSend.Answered(ChangesAnswer.Requested)

    override suspend fun challenge(
        taskId: Int,
        reviewFingerprint: String,
        reviewRequestedAt: OffsetDateTime?
    ): ChallengeAnswer = ChallengeAnswer.Issued(
        ApprovalChallenge(
            nonce = NONCE,
            taskId = taskId,
            reviewRequestedAt = reviewRequestedAt?.toString().orEmpty(),
            decision = DECISION,
            signingVersion = SIGNING_VERSION
        )
    )

    override suspend fun approve(
        approval: SignedApproval,
        reviewRequestedAt: OffsetDateTime?,
        idempotencyKey: String
    ): ApproveSend = ApproveSend.Answered(ApproveAnswer.Approved)

    override suspend fun forget(taskId: Int): Unit = Unit

    override suspend fun sign(
        prompt: ApprovalPrompt,
        signIn: suspend () -> SignInResult,
        challenge: suspend () -> ApprovalChallenge
    ): ApprovalOutcome {
        val issued = challenge()
        return ApprovalOutcome.Signed(SignedApproval(issued.taskId, issued.nonce, issued.reviewRequestedAt, SIGNATURE))
    }

    private const val NONCE = "stub-nonce"
    private const val DECISION = "approve"
    private const val SIGNING_VERSION = "1"
    private const val SIGNATURE = "stub-signature"
}

/**
 * Signs as when a finger does not match and the person closes the prompt: the
 * first signature ends as a cancel once the challenge is issued, and the next
 * is [StubApproval]'s, so a test can see the second press go through.
 */
internal class StubNoMatch : ApprovalSigning {
    private var hasRefused = false

    override suspend fun sign(
        prompt: ApprovalPrompt,
        signIn: suspend () -> SignInResult,
        challenge: suspend () -> ApprovalChallenge
    ): ApprovalOutcome {
        if (hasRefused) return StubApproval.sign(prompt, signIn, challenge)
        val _ = challenge()
        yield()
        hasRefused = true
        return ApprovalOutcome.Cancelled
    }
}
