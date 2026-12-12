package com.stridelikeaboss.core.data

import java.time.Instant
import kotlinx.coroutines.flow.Flow

/**
 * One review, from the server and the cache; [ReviewRepository] is the app's,
 * and tests pass a fake.
 */
public interface ReviewSource {
    /**
     * Fetches the review of [taskId] and hands it to [show], which says
     * whether the screen showed it; only a review it showed is cached.
     */
    public suspend fun load(taskId: Int, show: (Review, Instant) -> Boolean): ReviewLoad

    /** What the cache kept of the review of [taskId], or null when it holds nothing it can read. */
    public suspend fun cached(taskId: Int): CachedReview?

    /** Whether the device has a network now, then its changes. */
    public fun online(): Flow<Boolean>
}

/** How a [ReviewSource.load] ended. */
public sealed interface ReviewLoad {
    /** The server answered, and the answer went to `show`. */
    public data object Loaded : ReviewLoad

    /** The review is no longer waiting for the person (a 404); the cache forgot it. */
    public data object Gone : ReviewLoad

    /** No answer the screen can use came. */
    public data class Failed(val error: DecisionError) : ReviewLoad
}
