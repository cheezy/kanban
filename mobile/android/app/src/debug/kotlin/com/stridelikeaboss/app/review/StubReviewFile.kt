package com.stridelikeaboss.app.review

import com.stridelikeaboss.core.data.CachedReviewFile
import com.stridelikeaboss.core.data.ReviewFileLoad
import com.stridelikeaboss.core.data.ReviewFileSource
import com.stridelikeaboss.core.data.ReviewFileTarget
import com.stridelikeaboss.core.data.ShownReviewFile
import com.stridelikeaboss.core.data.toReviewFileDiff
import com.stridelikeaboss.core.network.StrideApi
import java.time.Clock
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flowOf

/**
 * A debug build's file of a review for a stub sign-in. The fixtures hold one
 * file, so it answers as the file asked for; it keeps nothing and is always online.
 */
internal class StubReviewFile(private val api: StrideApi, private val clock: Clock) : ReviewFileSource {
    override suspend fun load(
        target: ReviewFileTarget,
        current: () -> Boolean,
        show: (ShownReviewFile) -> Boolean
    ): ReviewFileLoad {
        val diff = api.getMyReviewFile(target.taskId, target.index, target.filesVersion).toReviewFileDiff()
        val asked = diff.copy(index = target.index, path = target.path, filesVersion = target.filesVersion)
        show(ShownReviewFile(asked, clock.instant(), moved = null))
        return ReviewFileLoad.Loaded
    }

    override suspend fun cached(target: ReviewFileTarget): CachedReviewFile? = null

    override fun online(): Flow<Boolean> = flowOf(true)
}
