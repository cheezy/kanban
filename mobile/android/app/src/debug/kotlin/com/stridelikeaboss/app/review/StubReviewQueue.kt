package com.stridelikeaboss.app.review

import com.stridelikeaboss.core.data.CachedReviewQueue
import com.stridelikeaboss.core.data.DecisionLoad
import com.stridelikeaboss.core.data.ReviewQueue
import com.stridelikeaboss.core.data.ReviewQueueSource
import com.stridelikeaboss.core.data.toQueue
import com.stridelikeaboss.core.network.StrideApi
import java.time.Clock
import java.time.Instant
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.flow.flowOf

/**
 * A debug build's review queue for a stub sign-in, from the shared fixtures:
 * it keeps nothing, hears nothing and is always online, so a stub launch
 * leaves nothing on the device.
 */
internal class StubReviewQueue(private val api: StrideApi, private val server: String, private val clock: Clock) :
    ReviewQueueSource {
    override suspend fun load(show: (ReviewQueue, Instant) -> Boolean): DecisionLoad {
        show(api.listMyReviews().toQueue(server), clock.instant())
        return DecisionLoad.Loaded
    }

    override suspend fun cached(): CachedReviewQueue? = null

    override fun inboxChanges(): Flow<Unit> = emptyFlow()

    override fun reconnects(): Flow<Unit> = emptyFlow()

    override fun online(): Flow<Boolean> = flowOf(true)
}
