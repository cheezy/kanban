package com.stridelikeaboss.core.data

import java.time.Instant
import kotlinx.coroutines.flow.Flow

/**
 * The person's targets from the server and the cache; [TargetRepository] is
 * the app's, and tests pass a fake. A load ends as [DecisionLoad] does, so a
 * failure reads the same on every screen.
 */
public interface TargetSource {
    /** Fetches the targets and hands them to [show], which says whether the screen showed them; only those are cached. */
    public suspend fun load(show: (List<Target>, Instant) -> Boolean): DecisionLoad

    /** What the cache kept, or null when it holds nothing it can read. */
    public suspend fun cached(): CachedTargets?

    /** Whether the device has a network now, then its changes. */
    public fun online(): Flow<Boolean>
}
