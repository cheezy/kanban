package com.stridelikeaboss.app.review

import com.stridelikeaboss.core.data.CachedReview
import com.stridelikeaboss.core.data.Review
import com.stridelikeaboss.core.data.ReviewLoad
import com.stridelikeaboss.core.data.ReviewSource
import com.stridelikeaboss.core.data.toReview
import com.stridelikeaboss.core.network.StrideApi
import java.time.Clock
import java.time.Instant
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flowOf

/**
 * A debug build's review for a stub sign-in, from the shared fixtures: it
 * keeps nothing and is always online, so a stub launch leaves nothing on the device.
 */
internal class StubReview(private val api: StrideApi, private val clock: Clock) : ReviewSource {
    override suspend fun load(taskId: Int, show: (Review, Instant) -> Boolean): ReviewLoad {
        show(api.getMyReview(taskId).toReview(), clock.instant())
        return ReviewLoad.Loaded
    }

    override suspend fun cached(taskId: Int): CachedReview? = null

    override fun online(): Flow<Boolean> = flowOf(true)
}
