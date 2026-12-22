package com.stridelikeaboss.feature.agents

import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.data.TargetGoal

/** One member goal's row on the Target screen: the goal, its board and where it stands. */
@Immutable
internal data class TargetGoalContent(
    val id: Int,
    val identifier: String,
    val title: String,
    val board: String,
    private val standing: GoalStanding
) : GoalStanding by standing {
    companion object {
        fun of(goal: TargetGoal): TargetGoalContent = TargetGoalContent(
            id = goal.id,
            identifier = goal.identifier,
            title = goal.title,
            board = goal.board,
            standing = GoalStanding.of(goal.counts, goal.waitingOnYou, goal.hookFailed, goal.completed)
        )
    }
}
