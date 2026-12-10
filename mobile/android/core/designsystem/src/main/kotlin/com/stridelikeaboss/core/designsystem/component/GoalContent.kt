package com.stridelikeaboss.core.designsystem.component

import androidx.compose.runtime.Immutable

/** One goal in a [GoalSection]. The identifier and title are the server's text, shown as sent. */
@Immutable
public data class GoalContent(
    val identifier: String,
    val title: String,
    val progress: ProgressCounts,
    val waitingOnYou: Int = 0,
    val hookFailed: Boolean = false
) {
    /**
     * The counts under the bar, in the design's order; a count of none is left
     * out. A failed hook is not among them: its pill takes the fraction's place.
     */
    internal val counts: List<GoalCount>
        get() =
            listOfNotNull(
                waitingOnYou.takeIf { it > 0 }?.let(GoalCount::WaitingOnYou),
                progress.doing.takeIf { it > 0 }?.let(GoalCount::InProgress)
            )
}

/**
 * A count under a goal's bar, with the tone its dot is drawn in, and whether
 * TalkBack reads it: a count the bar's state already reads is not read again.
 */
internal sealed interface GoalCount {
    val tone: StatusTone
    val read: Boolean

    data class WaitingOnYou(val count: Int) : GoalCount {
        override val tone: StatusTone get() = StatusTone.Review
        override val read: Boolean get() = true
    }

    data class InProgress(val count: Int) : GoalCount {
        override val tone: StatusTone get() = StatusTone.Doing
        override val read: Boolean get() = false
    }
}
