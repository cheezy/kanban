package com.stridelikeaboss.core.designsystem.component

import androidx.compose.ui.graphics.Color
import com.stridelikeaboss.core.designsystem.StrideColors

/** A status colour pair: the status ink on its soft fill, as a pill draws it. */
public enum class StatusTone {
    Backlog,
    Ready,
    Doing,
    Review,
    Done,
    Blocked;

    /** The status ink, which a status dot is filled with too. */
    public fun ink(colors: StrideColors): Color = when (this) {
        Backlog -> colors.stBacklog
        Ready -> colors.stReady
        Doing -> colors.stDoing
        Review -> colors.stReview
        Done -> colors.stDone
        Blocked -> colors.stBlocked
    }

    internal fun fill(colors: StrideColors): Color = when (this) {
        Backlog -> colors.stBacklogSoft
        Ready -> colors.stReadySoft
        Doing -> colors.stDoingSoft
        Review -> colors.stReviewSoft
        Done -> colors.stDoneSoft
        Blocked -> colors.stBlockedSoft
    }
}
