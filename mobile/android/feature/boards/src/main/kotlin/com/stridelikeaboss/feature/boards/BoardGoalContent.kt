package com.stridelikeaboss.feature.boards

import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.data.BoardGoal
import com.stridelikeaboss.core.designsystem.R as DesignR

/** A goal's small violet card (W3039): its identifier, title and done of total, as the page's goals list gives them. */
@Immutable
internal data class BoardGoalContent(
    val id: Int,
    val identifier: String,
    val title: String,
    val done: Int,
    val total: Int,
    /** The goal's own check, on a Backlog the person may change (W3040), else null. */
    val check: BoardGoalCheck? = null
) {
    /** What TalkBack reads for the goal's check: Select and its identifier. */
    val checkLabel: BoardsText get() = BoardsText(DesignR.string.boards_promote_select, listOf(identifier))

    /** What TalkBack adds after the check's name: the goal moves all of its Backlog tasks. */
    val checkHint: BoardsText get() = BoardsText(DesignR.string.boards_promote_goal_hint)

    /** The done of total at the card's far end, such as 1/4. */
    val fraction: BoardsText
        get() = BoardsText(DesignR.plurals.goal_progress_fraction, listOf(done, total), quantity = total)

    /** What TalkBack reads for the whole card: Goal, the identifier, the title and its progress. */
    val reading: BoardsText
        get() = BoardsText(
            DesignR.string.boards_goal_card,
            listOf(identifier, title, BoardsText(DesignR.plurals.progress_done, listOf(done, total), quantity = total))
        )

    companion object {
        fun of(goal: BoardGoal, check: BoardGoalCheck? = null): BoardGoalContent =
            BoardGoalContent(goal.id, goal.identifier, goal.title, goal.done, goal.total, check)
    }
}

/** A goal card's check: whether it is on, and whether a tap may change it now. */
@Immutable
internal data class BoardGoalCheck(val picked: Boolean, val enabled: Boolean)

/** How the goal card lays out its first line. */
internal object GoalCardLayout {
    /** At the largest font scale the done of total moves under the identifier. */
    private const val STACK_SCALE = 2f

    fun stacks(fontScale: Float): Boolean = fontScale >= STACK_SCALE
}
