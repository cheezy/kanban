package com.stridelikeaboss.core.data

import java.time.Instant
import kotlinx.coroutines.flow.Flow

/**
 * The agents and their goals from the server, the cache and the live channel;
 * [AgentRepository] is the app's, and tests pass a fake. A load ends as
 * [DecisionLoad] does, so a failure reads the same on every screen.
 */
public interface AgentSource {
    /**
     * Fetches the roster and hands it to [show], which says whether the
     * screen showed it; only an answer it showed is cached.
     */
    public suspend fun load(show: (AgentRoster, Instant) -> Boolean): DecisionLoad

    /** What the cache kept, or null when it holds nothing it can read. */
    public suspend fun cached(): CachedRoster?

    /** The whole states `me:agents` pushes while collected, cached as they come. */
    public fun live(): Flow<AgentRoster>

    /** A signal when the live channel connects again after a drop, while collected. */
    public fun reconnects(): Flow<Unit>

    /** Whether the device has a network now, then its changes. */
    public fun online(): Flow<Boolean>
}
