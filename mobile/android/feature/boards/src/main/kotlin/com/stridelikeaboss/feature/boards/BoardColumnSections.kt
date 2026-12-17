package com.stridelikeaboss.feature.boards

import androidx.compose.runtime.Immutable
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/** A row of a column's list: a goal's card, or a task's card set in under its goal or loose in its place. */
@Immutable
internal sealed interface BoardColumnRow {
    /** The row's key in the list, kept apart for goals and tasks, whose ids can match. */
    val key: String

    /** How far the row sits in from the column's edge. */
    val indent: Dp

    data class Goal(val goal: BoardGoalContent) : BoardColumnRow {
        override val key: String get() = "goal-${goal.id}"
        override val indent: Dp get() = 0.dp
    }

    data class Task(val card: BoardCardContent, val underGoal: Boolean) : BoardColumnRow {
        override val key: String get() = "card-${card.id}"
        override val indent: Dp get() = if (underGoal) GOAL_TASK_INDENT else 0.dp
    }

    companion object {
        /** The board's `margin-left` for a goal's tasks. */
        val GOAL_TASK_INDENT: Dp = 16.dp
    }
}

/**
 * Sets a column's cards under the goals the page names (W3039, as iOS W3033):
 * a goal's card stands at its first task's place with its tasks after it in
 * column order, and a task with no goal, or whose goal the page did not name,
 * keeps its place. A goal named twice, as two pages can, keeps the later counts.
 */
internal object BoardColumnSections {
    fun rows(cards: List<BoardCardContent>, goals: List<BoardGoalContent>): List<BoardColumnRow> {
        val goalsById = goals.associateBy { goal -> goal.id }
        val sections = mutableListOf<Section>()
        val sectionOfGoal = mutableMapOf<Int, Section>()
        for (card in cards) {
            val goal = card.parentId?.let(goalsById::get)
            val open = goal?.let { sectionOfGoal[it.id] }
            when {
                open != null -> open.cards += card
                goal == null -> sections += Section(null, mutableListOf(card))
                else -> sections += Section(goal, mutableListOf(card)).also { sectionOfGoal[goal.id] = it }
            }
        }
        return sections.flatMap(Section::rows)
    }

    private class Section(val goal: BoardGoalContent?, val cards: MutableList<BoardCardContent>) {
        fun rows(): List<BoardColumnRow> = listOfNotNull(goal?.let(BoardColumnRow::Goal)) +
            cards.map { card -> BoardColumnRow.Task(card, goal != null) }
    }
}
