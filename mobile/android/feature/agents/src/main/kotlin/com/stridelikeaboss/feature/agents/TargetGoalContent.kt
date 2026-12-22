package com.stridelikeaboss.feature.agents

import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.data.TargetGoal
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.ProgressCounts
import com.stridelikeaboss.core.designsystem.component.StatusTone

/**
 * One member goal's row on the Target screen: a pill in place of the fraction
 * when its hook failed or it is done, its progress, what waits on the person
 * and its board.
 */
@Immutable
internal data class TargetGoalContent(
    val id: Int,
    val identifier: String,
    val title: String,
    val board: String,
    val progress: ProgressCounts,
    val pill: TargetPill?,
    /** "4/9", or null when [pill] stands in its place. */
    val fraction: AgentsText?,
    /** "1 waiting on you · 2 in progress", or null when neither holds. */
    val note: AgentsText?,
    /** What TalkBack reads of [note]: the progress bar reads the tasks in progress already. */
    val noteReading: AgentsText?
) {
    companion object {
        fun of(goal: TargetGoal): TargetGoalContent {
            val counts = goal.counts
            val progress = ProgressCounts(
                total = counts.total,
                done = counts.completed,
                review = counts.review,
                doing = counts.doing,
                blocked = counts.blocked
            )
            val pill = when {
                goal.hookFailed -> TargetPill(DesignR.string.goal_hook_failed, StatusTone.Blocked)
                goal.completed -> TargetPill(DesignR.string.goal_done, StatusTone.Done)
                else -> null
            }
            val waiting = counted(DesignR.plurals.goal_waiting_on_you, goal.waitingOnYou)
            return TargetGoalContent(
                id = goal.id,
                identifier = goal.identifier,
                title = goal.title,
                board = goal.board,
                progress = progress,
                pill = pill,
                fraction = if (pill == null) fraction(progress) else null,
                note = joined(waiting, counted(DesignR.plurals.progress_in_progress, progress.doing)),
                noteReading = waiting
            )
        }

        private fun fraction(progress: ProgressCounts): AgentsText = AgentsText.plural(
            DesignR.plurals.goal_progress_fraction,
            progress.total,
            progress.done,
            progress.total
        )

        private fun counted(plural: Int, count: Int): AgentsText? =
            if (count > 0) AgentsText.plural(plural, count, count) else null

        private fun joined(first: AgentsText?, second: AgentsText?): AgentsText? {
            if (first == null || second == null) return first ?: second
            return AgentsText(DesignR.string.review_parts, listOf(first, second))
        }
    }
}
