package com.stridelikeaboss.core.designsystem.component

import androidx.annotation.StringRes
import androidx.compose.runtime.Immutable
import androidx.compose.ui.graphics.Color
import com.stridelikeaboss.core.designsystem.R
import com.stridelikeaboss.core.designsystem.StrideColors
import java.time.Duration

/**
 * What a [ReviewQueueCard] shows. The title, identifier, issue and agent name
 * are the server's text, shown as sent. [files] is null when the server could
 * not count the files, and [size] is null for a change that is not large.
 */
@Immutable
public data class ReviewQueueCardContent(
    val identifier: String,
    val title: String,
    val priority: Priority? = null,
    val holdsUp: Int = 0,
    val agent: AgentAvatarContent? = null,
    val issue: String? = null,
    val verdicts: List<Verdict> = emptyList(),
    val waited: Duration? = null,
    val waitTone: WaitTone = WaitTone.Recent,
    val files: Int? = null,
    val size: ReviewSizeLabel? = null
) {
    /** The count the "holds up" pill shows, or null when the review holds up nothing. */
    internal val holdsUpPill: Int?
        get() = holdsUp.takeIf { it > 0 }

    /** The count the tablet row's one pass pill reads, or null; a lone section keeps its own pill. */
    internal val allPassed: Int?
        get() = verdicts.size.takeIf { count -> count > 1 && verdicts.all { it.state == VerdictState.Passed } }

    /** Whether the row of the pill and the file count has anything to draw. */
    internal val showsSizeRow: Boolean
        get() = holdsUpPill != null || size != null || files != null
}

/**
 * What a queue card says about a large change: the phone card's pill ([label]) marks it
 * large, and the tablet row's note ([note]) names where it may be approved, when it may be.
 */
public enum class ReviewSizeLabel(@param:StringRes internal val label: Int, @param:StringRes internal val note: Int?) {
    Large(R.string.review_queue_large, R.string.review_queue_approve_here),
    TooLargeForPhone(R.string.review_queue_too_large_phone, R.string.review_queue_too_large_phone),
    LargeWithoutActions(R.string.review_queue_large, null)
}

/** How the tablet row draws a review's age: in ink-3, or in the blocked colour, read as a long wait. */
public enum class WaitTone(@param:StringRes internal val reading: Int?) {
    Recent(null),
    Long(R.string.decision_age_long);

    internal fun ink(colors: StrideColors): Color = when (this) {
        Recent -> colors.ink3
        Long -> colors.stBlocked
    }
}
