package com.stridelikeaboss.core.designsystem.component

import androidx.annotation.StringRes
import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.designsystem.R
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
    val files: Int? = null,
    val size: ReviewSizeLabel? = null
) {
    /** The count the "holds up" pill shows, or null when the review holds up nothing. */
    internal val holdsUpPill: Int?
        get() = holdsUp.takeIf { it > 0 }

    /** Whether the tablet row shows one "All passed" pill in place of the verdicts. */
    internal val allPassed: Boolean
        get() = verdicts.isNotEmpty() && verdicts.all { verdict -> verdict.state == VerdictState.Passed }

    /** Whether the row of the pill and the file count has anything to draw. */
    internal val showsSizeRow: Boolean
        get() = holdsUpPill != null || size != null || files != null
}

/** What a queue card says about a large change: whether this device may still approve it. */
public enum class ReviewSizeLabel(@param:StringRes internal val label: Int) {
    Large(R.string.review_queue_large),
    TooLargeForPhone(R.string.review_queue_too_large_phone)
}
