package com.stridelikeaboss.core.data

import java.time.Instant
import kotlinx.coroutines.flow.Flow

/**
 * The person's goals from the server and the cache, a filter and a page at a
 * time; [GoalListRepository] is the app's, and tests pass a fake.
 */
public interface GoalListSource {
    /**
     * Fetches [page], counted from 1, of [filter]'s goals and hands it to
     * [show], which says whether the screen showed it; a first page shown is cached.
     */
    public suspend fun load(filter: GoalsFilter, page: Int, show: (GoalPage, Instant) -> Boolean): DecisionLoad

    /** The first page the cache kept of [filter], or null when it holds nothing it can read. */
    public suspend fun cached(filter: GoalsFilter): CachedGoalPage?

    /** Whether the device has a network now, then its changes. */
    public fun online(): Flow<Boolean>
}
