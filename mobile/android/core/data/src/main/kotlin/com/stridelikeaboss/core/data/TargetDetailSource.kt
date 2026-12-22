package com.stridelikeaboss.core.data

import java.time.Instant
import kotlinx.coroutines.flow.Flow

/** One target, from the server and the cache; [TargetDetailRepository] is the app's, and tests pass a fake. */
public interface TargetDetailSource {
    /**
     * Fetches the target [targetId] and hands it to [show], which says
     * whether the screen showed it; only a target it showed is cached.
     */
    public suspend fun load(targetId: Int, show: (TargetDetail, Instant) -> Boolean): TargetLoad

    /** What the cache kept of the target [targetId], or null when it holds nothing it can read. */
    public suspend fun cached(targetId: Int): CachedTarget?

    /** Whether the device has a network now, then its changes. */
    public fun online(): Flow<Boolean>
}

/** How a [TargetDetailSource.load] ended. */
public enum class TargetLoad {
    /** The server answered, and the answer went to `show`. */
    LOADED,

    /** A 404: the target is gone or the person may not view it, and its cached copy is forgotten. */
    GONE,

    /** No answer the screen can use came. */
    FAILED
}
