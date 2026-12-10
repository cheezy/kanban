package com.stridelikeaboss.core.designsystem.component

import androidx.compose.runtime.Immutable

/** What a [GoalCard] shows. The identifier and title are the server's text, shown as sent. */
@Immutable
public data class GoalCardContent(
    val identifier: String,
    val title: String,
    val progress: ProgressCounts,
    val waitingOnYou: Int = 0,
    val hookFailed: Boolean = false
) {
    /** The pills under the bar, in the design's order; a count of none shows no pill. */
    internal val pills: List<GoalCardPill>
        get() =
            listOfNotNull(
                waitingOnYou.takeIf { it > 0 }?.let(GoalCardPill::WaitingOnYou),
                progress.doing.takeIf { it > 0 }?.let(GoalCardPill::InProgress),
                GoalCardPill.HookFailed.takeIf { hookFailed }
            )
}

/** A pill on a [GoalCard], with the tone it is drawn in. */
internal sealed interface GoalCardPill {
    val tone: StatusTone

    data class WaitingOnYou(val count: Int) : GoalCardPill {
        override val tone: StatusTone get() = StatusTone.Review
    }

    data class InProgress(val count: Int) : GoalCardPill {
        override val tone: StatusTone get() = StatusTone.Doing
    }

    data object HookFailed : GoalCardPill {
        override val tone: StatusTone get() = StatusTone.Blocked
    }
}
