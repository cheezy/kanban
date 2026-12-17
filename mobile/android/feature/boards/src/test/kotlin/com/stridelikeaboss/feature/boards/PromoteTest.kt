package com.stridelikeaboss.feature.boards

import androidx.lifecycle.SavedStateHandle
import com.stridelikeaboss.core.data.BoardColumn
import com.stridelikeaboss.core.data.ColumnPage
import com.stridelikeaboss.core.data.PromoteResult
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.StatusTone
import dagger.Lazy
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** Picking Backlog cards and moving them to Ready, in the Boards view model over a fake source. */
class PromoteTest {
    private val main = StandardTestDispatcher()
    private val source = FakeBoardSource()
    private val savedState = SavedStateHandle()
    private val viewModel = BoardsViewModel(Lazy { source }, savedState)

    private val state: BoardsUiState get() = viewModel.uiState.value
    private val backlog = Boards.page(cards = listOf(Boards.export, Boards.captured) + Boards.cards(2, from = 2702))

    @Before
    fun setMain() {
        Dispatchers.setMain(main)
    }

    @After
    fun resetMain() {
        Dispatchers.resetMain()
    }

    @Test
    fun `promotes the selected tasks with needs_review`() = runTest(main) {
        opened()
        viewModel.toggle(Boards.captured.id)
        viewModel.toggle(Boards.export.id)
        viewModel.setReview(true)
        viewModel.move()
        runCurrent()

        val call = source.promotes.single()
        assertEquals(Boards.web.id, call.boardId)
        assertEquals(listOf(Boards.export.id, Boards.captured.id), call.taskIds)
        assertTrue(call.needsReview)
        assertTrue(state.promoting)
        assertFalse(state.canMove)
        assertFalse(state.canChangePicks)
    }

    @Test
    fun `Move is hidden with nothing selected`() = runTest(main) {
        opened()

        assertFalse(state.showsPromoteBar)
        viewModel.move()
        runCurrent()
        assertTrue(source.promotes.isEmpty())

        viewModel.toggle(Boards.export.id)
        assertTrue(state.showsPromoteBar)
        assertEquals(BoardsText.plural(DesignR.plurals.boards_promote_move, 1), state.moveText)
    }

    @Test
    fun `a refusal keeps the selection and says why`() = runTest(main) {
        opened()
        viewModel.toggle(Boards.export.id)
        viewModel.setReview(true)
        viewModel.move()
        runCurrent()
        source.promotes.single().result.complete(PromoteResult.Full)
        runCurrent()

        assertEquals(setOf(Boards.export.id), state.picked)
        assertTrue(state.needsReview)
        assertFalse(state.promoting)
        assertEquals(PromoteNotice.of(PromoteResult.Full), state.notice)
        assertEquals(BoardsText(DesignR.string.boards_promote_full), state.notice?.text)
        assertEquals(StatusTone.Blocked, state.notice?.tone)
    }

    @Test
    fun `offline keeps the checks and disables Move`() = runTest(main) {
        opened()
        viewModel.toggle(Boards.export.id)
        source.network.value = false
        runCurrent()

        assertTrue(state.showsChecks)
        assertTrue(state.showsPromoteBar)
        assertTrue(state.showsOfflineNote)
        assertTrue(state.canChangePicks)
        assertFalse(state.canMove)
        viewModel.toggle(Boards.captured.id)
        viewModel.move()
        runCurrent()
        assertEquals(setOf(Boards.export.id, Boards.captured.id), state.picked)
        assertTrue(source.promotes.isEmpty())
    }

    @Test
    fun `a move shows the moved and already Ready counts`() = runTest(main) {
        opened()
        viewModel.toggle(Boards.export.id)
        viewModel.toggle(Boards.captured.id)
        viewModel.setReview(true)
        viewModel.move()
        runCurrent()
        source.promotes.single().result.complete(PromoteResult.Moved(1, 1))
        runCurrent()

        val moved = BoardsText.plural(DesignR.plurals.boards_promote_moved, 1)
        val already = BoardsText.plural(DesignR.plurals.boards_promote_already, 1)
        assertEquals(
            BoardsText(DesignR.string.boards_promote_moved_and_already, listOf(moved, already)),
            state.notice?.text
        )
        assertEquals(StatusTone.Done, state.notice?.tone)
        assertEquals(emptySet<Int>(), state.picked)
        assertFalse(state.needsReview)
        assertEquals(2, source.lists.size)
    }

    @Test
    fun `a move with none already in Ready says only how many moved`() {
        assertEquals(
            BoardsText.plural(DesignR.plurals.boards_promote_moved, 3),
            PromoteNotice.of(PromoteResult.Moved(3, 0)).text
        )
    }

    @Test
    fun `a move of tasks all already in Ready says only that`() {
        assertEquals(
            BoardsText.plural(DesignR.plurals.boards_promote_already, 2),
            PromoteNotice.of(PromoteResult.Moved(0, 2)).text
        )
    }

    @Test
    fun `a board with no Ready column says so`() {
        assertEquals(
            BoardsText(DesignR.string.boards_promote_no_ready),
            PromoteNotice.of(PromoteResult.NoReadyColumn).text
        )
    }

    @Test
    fun `a task or board no longer in reach says it is gone`() {
        assertEquals(BoardsText(DesignR.string.boards_promote_gone), PromoteNotice.of(PromoteResult.Gone).text)
    }

    @Test
    fun `a promote with no usable answer says it failed`() {
        assertEquals(BoardsText(DesignR.string.boards_promote_failed), PromoteNotice.of(PromoteResult.Failed).text)
    }

    @Test
    fun `a refusal is a blocked warning and a move a done tick`() {
        assertEquals(StatusTone.Blocked, PromoteNotice.of(PromoteResult.Gone).tone)
        assertEquals(DesignR.drawable.ic_warning, PromoteNotice.of(PromoteResult.Gone).icon)
        assertEquals(StatusTone.Done, PromoteNotice.of(PromoteResult.Moved(1, 0)).tone)
        assertEquals(R.drawable.ic_boards_moved, PromoteNotice.of(PromoteResult.Moved(1, 0)).icon)
    }

    @Test
    fun `stops at 100 picks`() = runTest(main) {
        opened(Boards.page(cards = Boards.cards(BoardsViewModel.PICK_LIMIT + 1, from = 3000), total = 101))
        for (id in 3000 until 3000 + BoardsViewModel.PICK_LIMIT + 1) viewModel.toggle(id)

        assertEquals(BoardsViewModel.PICK_LIMIT, state.picked.size)
        assertFalse(3000 + BoardsViewModel.PICK_LIMIT in state.picked)
        viewModel.toggle(3000)
        viewModel.toggle(3000 + BoardsViewModel.PICK_LIMIT)
        assertTrue(3000 + BoardsViewModel.PICK_LIMIT in state.picked)
    }

    @Test
    fun `a read-only board shows no checkboxes`() = runTest(main) {
        listed()
        viewModel.choose(Boards.shared.id)
        runCurrent()
        source.columns.last().answer(Boards.page(board = Boards.shared))
        runCurrent()

        assertFalse(state.showsChecks)
        assertFalse(state.cards.first().checkable)
        viewModel.toggle(Boards.export.id)
        assertEquals(emptySet<Int>(), state.picked)
        assertFalse(BoardsItem.HEADING in state.items)
    }

    @Test
    fun `rights changed to read-only drop the picks`() = runTest(main) {
        opened()
        viewModel.toggle(Boards.export.id)
        viewModel.move()
        runCurrent()
        source.promotes.single().result.complete(PromoteResult.Forbidden)
        runCurrent()
        source.lists.last().answer(
            Boards.all.map { board ->
                if (board ==
                    Boards.web
                ) {
                    board.copy(readOnly = true)
                } else {
                    board
                }
            }
        )
        runCurrent()

        assertEquals(emptySet<Int>(), state.picked)
        assertFalse(state.showsPromoteBar)
        assertEquals(BoardsText(DesignR.string.boards_promote_forbidden), state.notice?.text)
    }

    @Test
    fun `a task moved by someone else leaves the picks`() = runTest(main) {
        opened()
        viewModel.toggle(Boards.export.id)
        viewModel.toggle(Boards.captured.id)
        viewModel.move()
        runCurrent()
        source.promotes.single().result.complete(PromoteResult.Conflict)
        runCurrent()
        source.lists.last().answer(Boards.all)
        runCurrent()
        source.columns.last().answer(Boards.page(cards = listOf(Boards.captured)))
        runCurrent()

        assertEquals(setOf(Boards.captured.id), state.picked)
        assertEquals(BoardsText(DesignR.string.boards_promote_conflict), state.notice?.text)
    }

    @Test
    fun `a column with more pages keeps picks it has not shown`() = runTest(main) {
        opened(Boards.page(cards = listOf(Boards.export, Boards.captured), total = 140, nextPage = 2))
        viewModel.toggle(Boards.export.id)
        source.network.value = false
        runCurrent()
        source.network.value = true
        runCurrent()
        source.lists.last().answer(Boards.all)
        runCurrent()
        source.columns.last().answer(Boards.page(cards = Boards.cards(2, from = 2702), total = 140, nextPage = 2))
        runCurrent()

        assertEquals(setOf(Boards.export.id), state.picked)
    }

    @Test
    fun `Clear empties the selection`() = runTest(main) {
        opened()
        viewModel.toggle(Boards.export.id)
        viewModel.setReview(true)
        viewModel.clear()

        assertEquals(emptySet<Int>(), state.picked)
        assertFalse(state.needsReview)
        assertFalse(state.showsPromoteBar)
    }

    @Test
    fun `picks wait while a move is sent`() = runTest(main) {
        opened()
        viewModel.toggle(Boards.export.id)
        viewModel.move()
        runCurrent()
        viewModel.toggle(Boards.captured.id)
        viewModel.clear()
        viewModel.setReview(true)

        assertEquals(setOf(Boards.export.id), state.picked)
        assertFalse(state.needsReview)
    }

    @Test
    fun `another column drops the picks and an answer still on its way`() = runTest(main) {
        opened()
        viewModel.toggle(Boards.export.id)
        viewModel.setReview(true)
        viewModel.move()
        runCurrent()
        viewModel.select(BoardColumn.READY)
        runCurrent()
        source.promotes.single().result.complete(PromoteResult.Full)
        runCurrent()

        assertEquals(emptySet<Int>(), state.picked)
        assertFalse(state.needsReview)
        assertNull(state.notice)
        assertFalse(state.promoting)
        assertEquals(1, source.lists.size)
    }

    @Test
    fun `closing the notice keeps the picks`() = runTest(main) {
        opened()
        viewModel.toggle(Boards.export.id)
        viewModel.move()
        runCurrent()
        source.promotes.single().result.complete(PromoteResult.NoReadyColumn)
        runCurrent()
        assertEquals(BoardsText(DesignR.string.boards_promote_no_ready), state.notice?.text)
        viewModel.closeNotice()

        assertNull(state.notice)
        assertEquals(setOf(Boards.export.id), state.picked)
    }

    @Test
    fun `the picks and the switch come back after the process is gone`() = runTest(main) {
        opened()
        viewModel.toggle(Boards.export.id)
        viewModel.toggle(Boards.captured.id)
        viewModel.toggle(2702)
        viewModel.setReview(true)

        val restored = BoardsViewModel(Lazy { FakeBoardSource() }, savedState).uiState.value
        assertEquals(Boards.web.id, restored.boardId)
        assertEquals(setOf(Boards.export.id, Boards.captured.id, 2702), restored.picked)
        assertTrue(restored.needsReview)
    }

    @Test
    fun `a sign-out drops the answer of a move`() = runTest(main) {
        opened()
        viewModel.toggle(Boards.export.id)
        viewModel.move()
        runCurrent()
        viewModel.forget()
        source.promotes.single().result.complete(PromoteResult.Moved(1, 0))
        runCurrent()

        assertEquals(BoardsUiState(), state)
    }

    @Test
    fun `the heading shows over Backlog cards only`() = runTest(main) {
        opened()
        assertTrue(BoardsItem.HEADING in state.items)

        viewModel.select(BoardColumn.READY)
        runCurrent()
        source.columns.last().answer(Boards.page(column = BoardColumn.READY))
        runCurrent()
        assertFalse(BoardsItem.HEADING in state.items)
    }

    @Test
    fun `picking a goal sends it in goal_ids`() = runTest(main) {
        opened(Boards.goalsPage())
        viewModel.toggleGoal(Boards.longGoal.id)
        viewModel.toggleGoal(Boards.seats.id)
        viewModel.toggle(2701)
        viewModel.move()
        runCurrent()

        val call = source.promotes.single()
        assertEquals(listOf(2701), call.taskIds)
        assertEquals(listOf(Boards.seats.id, Boards.longGoal.id), call.goalIds)
        assertTrue(state.cards.single { it.id == 2720 }.picked)
    }

    @Test
    fun `a task under a picked goal is not sent again`() = runTest(main) {
        opened(Boards.goalsPage())
        viewModel.toggle(2715)
        viewModel.toggleGoal(Boards.seats.id)
        viewModel.toggle(2716)
        viewModel.toggle(2715)
        viewModel.move()
        runCurrent()

        assertEquals(emptyList<Int>(), source.promotes.single().taskIds)
        assertEquals(listOf(Boards.seats.id), source.promotes.single().goalIds)
        val held = state.cards.single { it.id == 2716 }
        assertTrue(held.picked)
        assertTrue(held.pickedWithGoal)
        assertFalse(held.canToggle)
        assertEquals(BoardsText(DesignR.string.boards_promote_with_goal), held.checkState)
    }

    @Test
    fun `clearing a goal leaves its tasks unpicked`() = runTest(main) {
        opened(Boards.goalsPage())
        viewModel.toggle(2715)
        viewModel.toggleGoal(Boards.seats.id)
        viewModel.toggleGoal(Boards.seats.id)

        assertEquals(emptySet<Int>(), state.picked)
        assertEquals(emptySet<Int>(), state.pickedGoals)
        assertFalse(state.cards.single { it.id == 2715 }.picked)
        assertFalse(state.showsPromoteBar)
    }

    @Test
    fun `a goal counts once in Move N to Ready`() = runTest(main) {
        opened(Boards.goalsPage())
        viewModel.toggleGoal(Boards.seats.id)
        viewModel.toggle(2701)

        assertTrue(state.showsPromoteBar)
        assertEquals(BoardsText.plural(DesignR.plurals.boards_promote_move, 2), state.moveText)
    }

    @Test
    fun `goals and tasks share the 100 limit`() = runTest(main) {
        val loose = Boards.cards(BoardsViewModel.PICK_LIMIT, from = 3000)
        opened(
            Boards.page(
                cards = loose + Boards.cards(1, from = 2715, parentId = Boards.seats.id),
                goals = listOf(Boards.seats)
            )
        )
        for (card in loose.dropLast(1)) viewModel.toggle(card.id)
        viewModel.toggle(2715)
        assertTrue(state.canPickGoal(Boards.seats.id))

        viewModel.toggleGoal(Boards.seats.id)
        viewModel.toggle(loose.last().id)
        assertEquals(BoardsViewModel.PICK_LIMIT, state.pickCount)
        assertFalse(loose.last().id in state.picked)

        viewModel.toggleGoal(Boards.seats.id)
        viewModel.toggle(loose.last().id)
        viewModel.toggleGoal(Boards.seats.id)
        assertFalse(state.canPickGoal(Boards.seats.id))
        assertEquals(emptySet<Int>(), state.pickedGoals)
    }

    @Test
    fun `more than 100 tasks keeps the picks and says why`() = runTest(main) {
        opened(Boards.goalsPage())
        viewModel.toggleGoal(Boards.seats.id)
        viewModel.move()
        runCurrent()
        source.promotes.single().result.complete(PromoteResult.GoalTooLarge)
        runCurrent()

        assertEquals(setOf(Boards.seats.id), state.pickedGoals)
        assertEquals(BoardsText(DesignR.string.boards_promote_goal_too_large), state.notice?.text)
        assertEquals(StatusTone.Blocked, state.notice?.tone)
    }

    @Test
    fun `a gone goal keeps the picks and says why`() = runTest(main) {
        opened(Boards.goalsPage())
        viewModel.toggleGoal(Boards.seats.id)
        viewModel.toggle(2701)
        viewModel.move()
        runCurrent()
        source.promotes.single().result.complete(PromoteResult.Gone)
        runCurrent()

        assertEquals(setOf(Boards.seats.id), state.pickedGoals)
        assertEquals(setOf(2701), state.picked)
        assertEquals(BoardsText(DesignR.string.boards_promote_gone), state.notice?.text)
    }

    @Test
    fun `no check on a goal outside Backlog`() = runTest(main) {
        opened(Boards.goalsPage())
        assertTrue(state.rows.filterIsInstance<BoardColumnRow.Goal>().all { row -> row.goal.check != null })
        viewModel.select(BoardColumn.READY)
        runCurrent()
        source.columns.last().answer(Boards.goalsPage().copy(column = BoardColumn.READY))
        runCurrent()

        assertTrue(state.rows.filterIsInstance<BoardColumnRow.Goal>().none { row -> row.goal.check != null })
        viewModel.toggleGoal(Boards.seats.id)
        assertEquals(emptySet<Int>(), state.pickedGoals)
    }

    @Test
    fun `no check on a goal of a read-only board`() = runTest(main) {
        listed()
        viewModel.choose(Boards.shared.id)
        runCurrent()
        source.columns.last().answer(Boards.goalsPage().copy(boardId = Boards.shared.id))
        runCurrent()

        assertTrue(state.rows.filterIsInstance<BoardColumnRow.Goal>().none { row -> row.goal.check != null })
        viewModel.toggleGoal(Boards.seats.id)
        assertEquals(emptySet<Int>(), state.pickedGoals)
    }

    @Test
    fun `a later page's task shows picked with its goal`() = runTest(main) {
        val first = Boards.page(
            cards = Boards.cards(1, from = 2715, parentId = Boards.seats.id),
            goals = listOf(Boards.seats),
            total = 2,
            nextPage = 2
        )
        opened(first)
        viewModel.toggleGoal(Boards.seats.id)
        viewModel.showMore()
        runCurrent()
        source.columns.last().answer(
            Boards.page(
                cards = Boards.cards(1, from = 2716, parentId = Boards.seats.id),
                goals = listOf(Boards.seats),
                page = 2,
                total = 2
            )
        )
        runCurrent()

        assertTrue(state.cards.single { it.id == 2716 }.pickedWithGoal)
        assertEquals(1, state.pickCount)
    }

    @Test
    fun `a restored task a page shows under its picked goal is sent once`() = runTest(main) {
        opened(Boards.goalsPage())
        viewModel.toggleGoal(Boards.seats.id)
        val restoredState =
            SavedStateHandle(mapOf("boards.board" to Boards.web.id, "boards.picked" to arrayListOf(2716)))
        restoredState["boards.goals"] = arrayListOf(Boards.seats.id)
        val restoredSource = FakeBoardSource()
        val restored = BoardsViewModel(Lazy { restoredSource }, restoredState)
        assertEquals(setOf(Boards.seats.id), restored.uiState.value.pickedGoals)

        restored.start()
        runCurrent()
        restoredSource.lists.single().answer(Boards.all)
        runCurrent()
        restoredSource.columns.last().answer(Boards.goalsPage())
        runCurrent()

        assertEquals(emptySet<Int>(), restored.uiState.value.picked)
        assertEquals(1, restored.uiState.value.pickCount)
    }

    @Test
    fun `rights taken away keep the goal's picks and say why`() = runTest(main) {
        opened(Boards.goalsPage())
        viewModel.toggleGoal(Boards.seats.id)
        viewModel.move()
        runCurrent()
        source.promotes.single().result.complete(PromoteResult.Forbidden)
        runCurrent()

        assertEquals(setOf(Boards.seats.id), state.pickedGoals)
        assertEquals(PromoteNotice.of(PromoteResult.Forbidden), state.notice)
    }

    @Test
    fun `a goal past Ready's WIP limit keeps the picks and says why`() = runTest(main) {
        opened(Boards.goalsPage())
        viewModel.toggleGoal(Boards.seats.id)
        viewModel.move()
        runCurrent()
        source.promotes.single().result.complete(PromoteResult.Full)
        runCurrent()

        assertEquals(setOf(Boards.seats.id), state.pickedGoals)
        assertEquals(PromoteNotice.of(PromoteResult.Full), state.notice)
    }

    @Test
    fun `Ready shows the goal's moved tasks after the refresh`() = runTest(main) {
        opened(Boards.goalsPage())
        viewModel.toggleGoal(Boards.seats.id)
        viewModel.move()
        runCurrent()
        source.promotes.single().result.complete(PromoteResult.Moved(2, 0))
        runCurrent()
        source.lists.last().answer(Boards.all)
        runCurrent()
        viewModel.select(BoardColumn.READY)
        runCurrent()
        source.columns.last().answer(
            Boards.page(
                cards = Boards.cards(2, from = 2715, parentId = Boards.seats.id),
                column = BoardColumn.READY,
                goals = listOf(Boards.seats)
            )
        )
        runCurrent()

        assertEquals(listOf("goal-901", "card-2715", "card-2716"), state.rows.map { row -> row.key })
        assertTrue(state.rows.filterIsInstance<BoardColumnRow.Goal>().none { row -> row.goal.check != null })
    }

    @Test
    fun `an older promote answer is ignored`() = runTest(main) {
        opened(Boards.goalsPage())
        viewModel.toggleGoal(Boards.seats.id)
        viewModel.move()
        runCurrent()
        viewModel.select(BoardColumn.READY)
        runCurrent()
        source.promotes.single().result.complete(PromoteResult.Moved(2, 0))
        runCurrent()

        assertEquals(emptySet<Int>(), state.pickedGoals)
        assertNull(state.notice)
        assertEquals(1, source.lists.size)
    }

    @Test
    fun `the notice shows the server's counts`() = runTest(main) {
        opened(Boards.goalsPage())
        viewModel.toggleGoal(Boards.seats.id)
        viewModel.toggle(2701)
        viewModel.move()
        runCurrent()
        source.promotes.single().result.complete(PromoteResult.Moved(3, 1))
        runCurrent()

        val moved = BoardsText.plural(DesignR.plurals.boards_promote_moved, 3)
        val already = BoardsText.plural(DesignR.plurals.boards_promote_already, 1)
        assertEquals(
            BoardsText(DesignR.string.boards_promote_moved_and_already, listOf(moved, already)),
            state.notice?.text
        )
        assertEquals(emptySet<Int>(), state.pickedGoals)
        assertEquals(2, source.lists.size)
    }

    @Test
    fun `offline a goal's check stays on and only Move waits`() = runTest(main) {
        opened(Boards.goalsPage())
        source.network.value = false
        runCurrent()
        viewModel.toggleGoal(Boards.seats.id)

        assertEquals(setOf(Boards.seats.id), state.pickedGoals)
        val goal = state.rows.filterIsInstance<BoardColumnRow.Goal>().single { row -> row.goal.id == Boards.seats.id }
        assertEquals(BoardGoalCheck(picked = true, enabled = true), goal.goal.check)
        assertFalse(state.canMove)
        viewModel.move()
        runCurrent()
        assertTrue(source.promotes.isEmpty())
    }

    /** Starts the screen and answers the boards list; the chosen board's column read is left waiting. */
    private fun TestScope.listed() {
        viewModel.start()
        runCurrent()
        source.lists.single().answer(Boards.all)
        runCurrent()
    }

    /** The Web app board's Backlog, answered with [page]. */
    private fun TestScope.opened(page: ColumnPage = backlog) {
        listed()
        viewModel.choose(Boards.web.id)
        runCurrent()
        source.columns.last().answer(page)
        runCurrent()
    }
}
