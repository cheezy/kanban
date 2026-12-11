package com.stridelikeaboss.core.data

import java.time.Instant
import kotlinx.coroutines.flow.Flow

/**
 * The review queue from the server, the cache and the live channel;
 * [ReviewQueueRepository] is the app's, and tests pass a fake.
 */
public interface ReviewQueueSource {
    /**
     * Fetches the queue and hands it to [show], which says whether the screen
     * showed it. A shown answer is cached and removes the cached reviews it no
     * longer lists; one dropped as stale still refuses a later store of a
     * review it left out. Neither removes anything from a full queue.
     */
    public suspend fun load(show: (ReviewQueue, Instant) -> Boolean): DecisionLoad

    /** What the cache kept, or null when it holds nothing it can read. */
    public suspend fun cached(): CachedReviewQueue?

    /** A signal for each state `me:inbox` pushes while collected; the queue is fetched again, never read from it. */
    public fun inboxChanges(): Flow<Unit>

    /** A signal when the live channel connects again after a drop, while collected. */
    public fun reconnects(): Flow<Unit>

    /** Whether the device has a network now, then its changes. */
    public fun online(): Flow<Boolean>
}
