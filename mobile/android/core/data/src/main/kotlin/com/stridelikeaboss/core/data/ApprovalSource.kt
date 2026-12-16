package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.auth.ApprovalChallenge
import com.stridelikeaboss.core.auth.SignedApproval
import java.time.OffsetDateTime

/**
 * An approval's two requests and the cache it clears; [ApprovalRepository]
 * is the app's, and tests pass a fake.
 */
public interface ApprovalSource {
    /** A one-time challenge for the version of the review whose fingerprint is [reviewFingerprint]. */
    public suspend fun challenge(
        taskId: Int,
        reviewFingerprint: String,
        reviewRequestedAt: OffsetDateTime?
    ): ChallengeAnswer

    /** Sends [approval] once, under [idempotencyKey], which a resend repeats unchanged. */
    public suspend fun approve(
        approval: SignedApproval,
        reviewRequestedAt: OffsetDateTime?,
        idempotencyKey: String
    ): ApproveSend

    /** Forgets the cached review of [taskId] and its diffs, and refuses any load still in flight. */
    public suspend fun forget(taskId: Int)
}

/** What the server said to a request for a challenge. */
public sealed interface ChallengeAnswer {
    public class Issued(public val challenge: ApprovalChallenge) : ChallengeAnswer

    public data class Refused(val answer: ApproveAnswer) : ChallengeAnswer
}

/** How one send of an approval ended. */
public sealed interface ApproveSend {
    public data class Answered(val answer: ApproveAnswer) : ApproveSend

    /** No answer came, so the approval may or may not have been made. */
    public data object Unreachable : ApproveSend
}

/** What the server said to an approval, or to the challenge before it. */
public sealed interface ApproveAnswer {
    public data object Approved : ApproveAnswer

    /** A 409: decided by someone else, or changed since it was loaded. */
    public data class Conflict(val conflict: ReviewConflict) : ApproveAnswer

    /** A 404: the review left the person's hands. */
    public data object Gone : ApproveAnswer

    /** A 422 `too_large_for_phone`: this device cannot approve a change this size. */
    public data object TooLarge : ApproveAnswer

    public data class Refused(val reason: ApprovalRefusal) : ApproveAnswer
}

/** Why an approval was refused, as the person is told. */
public enum class ApprovalRefusal {
    /** The challenge expired or was used: a new tap starts again. */
    EXPIRED,

    /** The signature was missing or did not verify. */
    REFUSED,

    /** A 403 that is not about the plan. */
    NOT_ALLOWED,

    /** A 403 `plan_required`: the person's plan does not include the app. */
    PLAN_REQUIRED,

    /** A 429. */
    RATE_LIMITED,
    FAILED
}
