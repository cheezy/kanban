package com.stridelikeaboss.feature.review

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
import java.time.OffsetDateTime
import kotlinx.coroutines.CompletableDeferred

/** An [ApprovalSource] whose challenge and approval answers a test sets, recording what was asked and sent. */
internal class FakeApprovalSource : ApprovalSource {
    var challengeAnswer: (Int) -> ChallengeAnswer = { taskId -> ChallengeAnswer.Issued(challenge(taskId)) }

    /** Each send's answer in turn; the last one repeats. */
    var sends: List<ApproveSend> = listOf(ApproveSend.Answered(ApproveAnswer.Approved))

    val challenges = mutableListOf<Challenged>()
    val approvals = mutableListOf<Sent>()
    val forgotten = mutableListOf<Int>()
    private var gate: CompletableDeferred<ApproveSend>? = null

    override suspend fun challenge(
        taskId: Int,
        reviewFingerprint: String,
        reviewRequestedAt: OffsetDateTime?
    ): ChallengeAnswer {
        challenges += Challenged(taskId, reviewFingerprint, reviewRequestedAt)
        return challengeAnswer(taskId)
    }

    override suspend fun approve(
        approval: SignedApproval,
        reviewRequestedAt: OffsetDateTime?,
        idempotencyKey: String
    ): ApproveSend {
        approvals += Sent(approval, reviewRequestedAt, idempotencyKey)
        gate?.let { held ->
            gate = null
            return held.await()
        }
        return sends[minOf(approvals.size, sends.size) - 1]
    }

    override suspend fun forget(taskId: Int) {
        forgotten += taskId
    }

    /** Holds the next send's answer until the test completes the returned gate. */
    fun holdNext(): CompletableDeferred<ApproveSend> = CompletableDeferred<ApproveSend>().also { held -> gate = held }

    data class Challenged(val taskId: Int, val fingerprint: String, val requestedAt: OffsetDateTime?)

    data class Sent(val approval: SignedApproval, val requestedAt: OffsetDateTime?, val key: String)

    companion object {
        const val NONCE = "nonce-1"
        const val SIGNATURE = "signature-1"

        fun challenge(taskId: Int): ApprovalChallenge =
            ApprovalChallenge(NONCE, taskId, "2026-12-11T09:30:00Z", "approve", "1")
    }
}

/** An [ApprovalSigning] that fetches the challenge and signs it, unless a test makes it end otherwise. */
internal class FakeApprovalSigning : ApprovalSigning {
    /** Null signs the challenge; any other outcome ends the signing without fetching one. */
    var outcome: ApprovalOutcome? = null
    val prompts = mutableListOf<ApprovalPrompt>()

    override suspend fun sign(
        prompt: ApprovalPrompt,
        signIn: suspend () -> SignInResult,
        challenge: suspend () -> ApprovalChallenge
    ): ApprovalOutcome {
        prompts += prompt
        outcome?.let { ended -> return ended }
        val issued = challenge()
        return ApprovalOutcome.Signed(
            SignedApproval(issued.taskId, issued.nonce, issued.reviewRequestedAt, FakeApprovalSource.SIGNATURE)
        )
    }
}

/** Idempotency keys in turn, "key-1", "key-2" and on, so a test can tell one tap's send from the next. */
internal class CountingKeys : () -> String {
    private var made = 0

    override fun invoke(): String {
        made += 1
        return "key-$made"
    }
}
