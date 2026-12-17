package com.stridelikeaboss.feature.boards

import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.data.BoardCard
import com.stridelikeaboss.core.data.BoardGoal
import com.stridelikeaboss.core.designsystem.R as DesignR
import org.junit.Assert.assertEquals
import org.junit.Test

/** How a column's cards are set under the goals the page names (W3039). */
class BoardColumnSectionsTest {
    private val seats = BoardGoalContent.of(Boards.seats)
    private val loose = cards(Boards.cards(2, from = 10))
    private val seatTasks = cards(Boards.cards(2, from = 20, parentId = Boards.seats.id))

    @Test
    fun `a goal card heads its tasks at its first task's place`() {
        val rows = BoardColumnSections.rows(listOf(loose[0], seatTasks[0], loose[1], seatTasks[1]), listOf(seats))

        assertEquals(
            listOf(
                BoardColumnRow.Task(loose[0], underGoal = false),
                BoardColumnRow.Goal(seats),
                BoardColumnRow.Task(seatTasks[0], underGoal = true),
                BoardColumnRow.Task(seatTasks[1], underGoal = true),
                BoardColumnRow.Task(loose[1], underGoal = false)
            ),
            rows
        )
    }

    @Test
    fun `tasks with no goal keep their places`() {
        val rows = BoardColumnSections.rows(loose, listOf(seats))

        assertEquals(loose.map { card -> BoardColumnRow.Task(card, underGoal = false) }, rows)
    }

    @Test
    fun `a later page's task joins its goal`() {
        val later = cards(Boards.cards(1, from = 150, parentId = Boards.seats.id)).single()

        val rows = BoardColumnSections.rows(listOf(seatTasks[0]) + loose + later, listOf(seats))

        assertEquals(
            listOf(
                BoardColumnRow.Goal(seats),
                BoardColumnRow.Task(seatTasks[0], underGoal = true),
                BoardColumnRow.Task(later, underGoal = true),
                BoardColumnRow.Task(loose[0], underGoal = false),
                BoardColumnRow.Task(loose[1], underGoal = false)
            ),
            rows
        )
    }

    @Test
    fun `a goal the page did not name leaves its tasks as plain cards`() {
        val archived = cards(Boards.cards(2, from = 30, parentId = 999))

        val rows = BoardColumnSections.rows(archived, listOf(seats))

        assertEquals(archived.map { card -> BoardColumnRow.Task(card, underGoal = false) }, rows)
    }

    @Test
    fun `a page with no goals shows plain cards`() {
        val rows = BoardColumnSections.rows(seatTasks, emptyList())

        assertEquals(seatTasks.map { card -> BoardColumnRow.Task(card, underGoal = false) }, rows)
    }

    @Test
    fun `an empty column has no rows`() {
        assertEquals(emptyList<BoardColumnRow>(), BoardColumnSections.rows(emptyList(), listOf(seats)))
    }

    @Test
    fun `done of total comes from the goals list`() {
        val goal = BoardColumnSections.rows(seatTasks, listOf(seats)).first() as BoardColumnRow.Goal

        assertEquals(
            BoardsText(DesignR.plurals.goal_progress_fraction, listOf(1, 4), quantity = 4),
            goal.goal.fraction
        )
    }

    @Test
    fun `TalkBack reads the goal's identifier, title and progress`() {
        assertEquals(
            BoardsText(
                DesignR.string.boards_goal_card,
                listOf(
                    "G512",
                    "Seat management for organizations",
                    BoardsText(DesignR.plurals.progress_done, listOf(1, 4), quantity = 4)
                )
            ),
            seats.reading
        )
    }

    @Test
    fun `a goal named twice keeps the later counts`() {
        val newer = BoardGoalContent.of(BoardGoal(Boards.seats.id, "G512", "Seat management", done = 3, total = 4))

        val rows = BoardColumnSections.rows(seatTasks, listOf(seats, newer))

        assertEquals(BoardColumnRow.Goal(newer), rows.first())
    }

    @Test
    fun `a goal's tasks sit 16 dp in and its card does not`() {
        assertEquals(16.dp, BoardColumnRow.Task(seatTasks[0], underGoal = true).indent)
        assertEquals(0.dp, BoardColumnRow.Task(loose[0], underGoal = false).indent)
        assertEquals(0.dp, BoardColumnRow.Goal(seats).indent)
    }

    @Test
    fun `a goal and a task with the same id keep different keys`() {
        val twin = cards(Boards.cards(1, from = Boards.seats.id)).single()

        assertEquals("goal-901", BoardColumnRow.Goal(seats).key)
        assertEquals("card-901", BoardColumnRow.Task(twin, underGoal = false).key)
    }

    private fun cards(cards: List<BoardCard>): List<BoardCardContent> =
        cards.map { card -> BoardCardContent.of(card, checkable = false, picked = false) }
}
