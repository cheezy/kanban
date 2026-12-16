package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.auth.ApprovalChallenge
import com.stridelikeaboss.core.auth.SignedApproval
import com.stridelikeaboss.core.network.ApiFailure
import com.stridelikeaboss.core.network.SessionException
import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.apiCall
import com.stridelikeaboss.core.network.generated.models.ApprovalChallengeRequest
import com.stridelikeaboss.core.network.generated.models.ApproveReviewRequest
import java.time.OffsetDateTime

/**
 * An approval through the one API client: the challenge, then the signed
 * approval. A refusal is sorted by its status, and a 403 or 422 by its body's
 * `error` and `reason`; a 403 whose body says nothing reads as not allowed.
 */
public class ApprovalRepository internal constructor(private val api: StrideApi, private val cache: Cache) :
    ApprovalSource {
    override suspend fun challenge(
        taskId: Int,
        reviewFingerprint: String,
        reviewRequestedAt: OffsetDateTime?
    ): ChallengeAnswer = apiCall(
        {
            val issued = api.createMyReviewApprovalChallenge(
                taskId,
                ApprovalChallengeRequest(reviewFingerprint, reviewRequestedAt)
            ).data
            ChallengeAnswer.Issued(
                ApprovalChallenge(
                    nonce = issued.nonce,
                    taskId = issued.taskId,
                    reviewRequestedAt = issued.reviewRequestedAt,
                    decision = issued.decision.value,
                    signingVersion = issued.signingVersion.value
                )
            )
        },
        { refused -> ChallengeAnswer.Refused(answer(refused.status, refused.body)) }
    ) { ChallengeAnswer.Refused(ApproveAnswer.Refused(ApprovalRefusal.FAILED)) }

    override suspend fun approve(
        approval: SignedApproval,
        reviewRequestedAt: OffsetDateTime?,
        idempotencyKey: String
    ): ApproveSend = apiCall(
        { send(approval, reviewRequestedAt, idempotencyKey) },
        { refused -> ApproveSend.Answered(answer(refused.status, refused.body)) }
    ) { failure ->
        when (failure) {
            ApiFailure.UNREACHABLE -> ApproveSend.Unreachable
            ApiFailure.REFUSED -> ApproveSend.Answered(ApproveAnswer.Refused(ApprovalRefusal.FAILED))
        }
    }

    /** A sign-in the server refused sends nothing again, so it is a failure, not a transport one to resend. */
    private suspend fun send(
        approval: SignedApproval,
        reviewRequestedAt: OffsetDateTime?,
        idempotencyKey: String
    ): ApproveSend = try {
        api.approveMyReview(
            approval.taskId,
            ApproveReviewRequest(reviewRequestedAt, approval.nonce, approval.signature),
            idempotencyKey
        )
        ApproveSend.Answered(ApproveAnswer.Approved)
    } catch (_: SessionException.SignedOut) {
        ApproveSend.Answered(ApproveAnswer.Refused(ApprovalRefusal.FAILED))
    }

    override suspend fun forget(taskId: Int) {
        cache.forgetReviewQuietly(taskId)
    }

    public companion object {
        /** The app's approvals over its one API client and cache. */
        public fun create(api: StrideApi, cache: Cache): ApprovalSource = ApprovalRepository(api, cache)

        /** What a refusal with [status] and [body] means for the approval. */
        internal fun answer(status: Int, body: String?): ApproveAnswer = when (status) {
            FORBIDDEN -> ApproveAnswer.Refused(
                if (refusalField(body, ERROR) == PLAN_REQUIRED) {
                    ApprovalRefusal.PLAN_REQUIRED
                } else {
                    ApprovalRefusal.NOT_ALLOWED
                }
            )

            NOT_FOUND -> ApproveAnswer.Gone

            CONFLICT -> ReviewConflict.fromBody(body)?.let { conflict -> ApproveAnswer.Conflict(conflict) }
                ?: ApproveAnswer.Refused(ApprovalRefusal.FAILED)

            UNPROCESSABLE -> unprocessable(body)

            TOO_MANY_REQUESTS -> ApproveAnswer.Refused(ApprovalRefusal.RATE_LIMITED)

            else -> ApproveAnswer.Refused(ApprovalRefusal.FAILED)
        }

        private fun unprocessable(body: String?): ApproveAnswer = when (refusalField(body, ERROR)) {
            TOO_LARGE_FOR_PHONE -> ApproveAnswer.TooLarge

            SIGNATURE_REJECTED -> ApproveAnswer.Refused(
                when (refusalField(body, REASON)) {
                    EXPIRED, REUSED -> ApprovalRefusal.EXPIRED
                    else -> ApprovalRefusal.REFUSED
                }
            )

            else -> ApproveAnswer.Refused(ApprovalRefusal.FAILED)
        }

        private const val FORBIDDEN = 403
        private const val NOT_FOUND = 404
        private const val CONFLICT = 409
        private const val UNPROCESSABLE = 422
        private const val TOO_MANY_REQUESTS = 429
        private const val ERROR = "error"
        private const val REASON = "reason"
        private const val PLAN_REQUIRED = "plan_required"
        private const val TOO_LARGE_FOR_PHONE = "too_large_for_phone"
        private const val SIGNATURE_REJECTED = "signature_rejected"
        private const val EXPIRED = "expired"
        private const val REUSED = "reused"
    }
}

/** Forgets a review in a cache that may not open now; the refusal of later stores holds all the same. */
internal suspend fun Cache.forgetReviewQuietly(taskId: Int) {
    try {
        forgetReview(taskId)
    } catch (_: CacheException) {
        // The review is already refused for later stores; the scrub it owes runs at the next open.
    }
}
