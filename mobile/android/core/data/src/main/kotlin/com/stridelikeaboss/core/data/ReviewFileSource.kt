package com.stridelikeaboss.core.data

import kotlinx.coroutines.flow.Flow

/**
 * A review's changed files, from the server and the cache; [ReviewFileRepository]
 * is the app's, and tests pass a fake.
 */
public interface ReviewFileSource {
    /**
     * Fetches the file [target] names and hands it to [show], which says whether
     * the screen showed it; only a file it showed is cached. A first 409 reloads
     * the review, stored only while [current] holds, and asks once more for the same path.
     */
    public suspend fun load(
        target: ReviewFileTarget,
        current: () -> Boolean,
        show: (ShownReviewFile) -> Boolean
    ): ReviewFileLoad

    /** What the cache kept of the file [target] names, or null when it holds nothing it can read. */
    public suspend fun cached(target: ReviewFileTarget): CachedReviewFile?

    /** Whether the device has a network now, then its changes. */
    public fun online(): Flow<Boolean>
}

/** How a [ReviewFileSource.load] ended. */
public sealed interface ReviewFileLoad {
    /** The server answered, and the answer went to `show`. */
    public data object Loaded : ReviewFileLoad

    /** The file is no longer in the review: a 404, a second 409, or a path the reloaded review lacks. */
    public data object Gone : ReviewFileLoad

    /** No answer the screen can use came; [moved] says where a 409 found the file first. */
    public data class Failed(val error: DecisionError, val moved: ReviewFileMove? = null) : ReviewFileLoad
}
