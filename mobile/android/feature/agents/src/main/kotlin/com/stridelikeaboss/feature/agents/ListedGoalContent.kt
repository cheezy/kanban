package com.stridelikeaboss.feature.agents

import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.data.ListedGoal
import com.stridelikeaboss.core.designsystem.R as DesignR

/** One goal's row on the Goals list: the goal, its board and target, and where it stands. */
@Immutable
internal data class ListedGoalContent(
    val id: Int,
    val identifier: String,
    val title: String,
    val board: String,
    /** The target's name, or No target. */
    val target: AgentsText,
    val hasTarget: Boolean,
    private val standing: GoalStanding
) : GoalStanding by standing {
    companion object {
        fun of(goal: ListedGoal): ListedGoalContent = ListedGoalContent(
            id = goal.id,
            identifier = goal.identifier,
            title = goal.title,
            board = goal.board,
            target = goal.target?.let { name -> AgentsText(resource = null, verbatim = name) }
                ?: AgentsText(DesignR.string.goals_no_target),
            hasTarget = goal.target != null,
            standing = GoalStanding.of(goal.counts, goal.waitingOnYou, goal.hookFailed, goal.completed)
        )
    }
}
