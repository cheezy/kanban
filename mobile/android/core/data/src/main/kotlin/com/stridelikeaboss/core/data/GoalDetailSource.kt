package com.stridelikeaboss.core.data

import java.time.Instant
import kotlinx.coroutines.flow.Flow

/** One goal, from the server and the cache; [GoalDetailRepository] is the app's, and tests pass a fake. */
public interface GoalDetailSource {
    /**
     * Fetches the goal [goalId] and hands it to [show], which says whether
     * the screen showed it; only a goal it showed is cached.
     */
    public suspend fun load(goalId: Int, show: (GoalDetail, Instant) -> Boolean): GoalLoad

    /** What the cache kept of the goal [goalId], or null when it holds nothing it can read. */
    public suspend fun cached(goalId: Int): CachedGoal?

    /** Whether the device has a network now, then its changes. */
    public fun online(): Flow<Boolean>
}

/** How a [GoalDetailSource.load] ended. */
public enum class GoalLoad {
    /** The server answered, and the answer went to `show`. */
    LOADED,

    /** A 404: the goal is archived, gone or not the person's to see, and its cached copy is forgotten. */
    GONE,

    /** No answer the screen can use came. */
    FAILED
}
