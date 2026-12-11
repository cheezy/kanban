package com.stridelikeaboss.core.data

import java.time.Instant
import kotlinx.coroutines.flow.Flow

/**
 * The decisions waiting on the person, from the server, the cache and the
 * live channel; [DecisionRepository] is the app's, and tests pass a fake.
 */
public interface DecisionSource {
    /**
     * Fetches the decisions and hands them to [show], which says whether the
     * screen showed them; only an answer it showed is cached, so the cache
     * never keeps an answer the screen dropped as stale.
     */
    public suspend fun load(show: (DecisionInbox, Instant) -> Boolean): DecisionLoad

    /** What the cache kept, or null when it holds nothing it can read. */
    public suspend fun cached(): CachedInbox?

    /** The whole states `me:inbox` pushes while collected, cached as they come. */
    public fun live(): Flow<DecisionInbox>

    /** A signal when the live channel connects again after a drop, while collected. */
    public fun reconnects(): Flow<Unit>

    /** Whether the device has a network now, then its changes. */
    public fun online(): Flow<Boolean>
}

/** The decisions the cache kept and when they were fetched. */
public data class CachedInbox(val inbox: DecisionInbox, val fetchedAt: Instant)

/** How a [DecisionSource.load] ended. */
public sealed interface DecisionLoad {
    /** The server answered, and the answer went to `show`. */
    public data object Loaded : DecisionLoad

    /** No answer the screen can use came. */
    public data class Failed(val error: DecisionError) : DecisionLoad
}

/** Why the decisions did not load. */
public enum class DecisionError {
    /** No answer came: offline, a timeout, or no usable token just now. */
    UNREACHABLE,

    /** The server answered with an error, or with a body the app cannot read. */
    REFUSED
}
