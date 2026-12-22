package com.stridelikeaboss.feature.agents

import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.data.AgentGoalCounts
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.ProgressCounts
import com.stridelikeaboss.core.designsystem.component.StatusTone

/** Where a goal's row says it stands: its pill or fraction, its progress and its note. */
@Immutable
internal interface GoalStanding {
    val progress: ProgressCounts

    /** Hook failed or Done, or null for a goal that is neither. */
    val pill: TargetPill?

    /** "4/9", or null when [pill] stands in its place. */
    val fraction: AgentsText?

    /** "1 waiting on you · 2 in progress", or null when neither holds. */
    val note: AgentsText?

    /** What TalkBack reads of [note]: the progress bar reads the tasks in progress already. */
    val noteReading: AgentsText?

    private data class Counted(
        override val progress: ProgressCounts,
        override val pill: TargetPill?,
        override val fraction: AgentsText?,
        override val note: AgentsText?,
        override val noteReading: AgentsText?
    ) : GoalStanding

    companion object {
        fun of(counts: AgentGoalCounts, waitingOnYou: Int, hookFailed: Boolean, completed: Boolean): GoalStanding {
            val progress = counts.toProgress()
            val pill = when {
                hookFailed -> TargetPill(DesignR.string.goal_hook_failed, StatusTone.Blocked)
                completed -> TargetPill(DesignR.string.goal_done, StatusTone.Done)
                else -> null
            }
            val waiting = counted(DesignR.plurals.goal_waiting_on_you, waitingOnYou)
            return Counted(
                progress = progress,
                pill = pill,
                fraction = if (pill == null) progress.fraction() else null,
                note = joined(waiting, counted(DesignR.plurals.progress_in_progress, progress.doing)),
                noteReading = waiting
            )
        }

        private fun counted(plural: Int, count: Int): AgentsText? =
            if (count > 0) AgentsText.plural(plural, count, count) else null

        private fun joined(first: AgentsText?, second: AgentsText?): AgentsText? {
            if (first == null || second == null) return first ?: second
            return AgentsText(DesignR.string.review_parts, listOf(first, second))
        }
    }
}
