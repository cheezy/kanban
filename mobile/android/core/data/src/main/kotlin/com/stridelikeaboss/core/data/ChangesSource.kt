package com.stridelikeaboss.core.data

import java.time.OffsetDateTime

/**
 * A request for changes on a review, and the cache it clears; [ChangesRepository]
 * is the app's, and tests pass a fake.
 */
public interface ChangesSource {
    /** Sends [notes] once, under [idempotencyKey], which a resend repeats unchanged with the same body. */
    public suspend fun requestChanges(
        taskId: Int,
        reviewRequestedAt: OffsetDateTime?,
        notes: String,
        idempotencyKey: String
    ): ChangesSend

    /** Forgets the cached review of [taskId] and its diffs, and refuses any load still in flight. */
    public suspend fun forget(taskId: Int)
}

/** How one send of a request for changes ended. */
public sealed interface ChangesSend {
    public data class Answered(val answer: ChangesAnswer) : ChangesSend

    /** No answer came, so the changes may or may not have been requested. */
    public data object Unreachable : ChangesSend
}

/** What the server said to a request for changes. */
public sealed interface ChangesAnswer {
    public data object Requested : ChangesAnswer

    /** A 409: decided by someone else, or changed since it was loaded. */
    public data class Conflict(val conflict: ReviewConflict) : ChangesAnswer

    /** A 404: the review left the person's hands. */
    public data object Gone : ChangesAnswer

    public data class Refused(val reason: ChangesRefusal) : ChangesAnswer
}

/** Why a request for changes was refused, as the person is told. */
public enum class ChangesRefusal {
    /** A 403 that is not about the plan. */
    NOT_ALLOWED,

    /** A 403 `plan_required`: the person's plan does not include the app. */
    PLAN_REQUIRED,

    /** A 422: the server did not accept the notes. */
    NOTES_REFUSED,

    /** A 429. */
    RATE_LIMITED,
    FAILED
}
