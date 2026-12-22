package com.stridelikeaboss.feature.boards

import com.stridelikeaboss.core.data.Board
import com.stridelikeaboss.core.data.BoardColumn
import com.stridelikeaboss.core.data.BoardGroup
import com.stridelikeaboss.core.data.CachedBoards
import com.stridelikeaboss.core.data.CachedColumn
import com.stridelikeaboss.core.data.ColumnPage
import com.stridelikeaboss.core.designsystem.R as DesignR
import dagger.Lazy
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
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

/** The Boards screen's view model over a fake source. */
class BoardsViewModelTest {
    // One scheduler for Main and the test body, so runTest drives the view model's scope.
    private val main = StandardTestDispatcher()
    private val source = FakeBoardSource()
    private val viewModel = BoardsViewModel(Lazy { source })

    private val state: BoardsUiState get() = viewModel.uiState.value
    private val lastColumn: FakeBoardSource.ColumnRead get() = source.columns.last()

    @Before
    fun setMain() {
        Dispatchers.setMain(main)
    }

    @After
    fun resetMain() {
        Dispatchers.resetMain()
    }

    @Test
    fun `groups boards by workspace, then Personal, then shared`() = runTest(main) {
        listed()

        assertEquals(
            listOf(BoardGroup.Workspace(3, "Platform"), BoardGroup.Personal, BoardGroup.Shared),
            state.sections?.map { section -> section.group }
        )
        assertEquals(listOf("API", "Web app"), state.sections?.first()?.boards?.map { board -> board.name })
        assertEquals(Boards.api.id, state.boardId)
        assertEquals(
            listOf(BoardsText.verbatim("Platform"), BoardsText(DesignR.string.boards_group_personal)),
            state.menu.take(2).map { group -> group.heading }
        )
    }

    @Test
    fun `column chips show counts`() = runTest(main) {
        listed()
        viewModel.choose(Boards.web.id)
        runCurrent()

        assertEquals(listOf(14, 3, 2, 1, null), state.chips.map { chip -> chip.count })
        assertEquals(listOf(true, false, false, false, false), state.chips.map { chip -> chip.chosen })
    }

    @Test
    fun `a captured card reads 0 criteria, 0 files`() = runTest(main) {
        opened(Boards.page(cards = listOf(Boards.captured)))

        assertEquals(
            listOf(
                BoardsText.plural(DesignR.plurals.boards_card_criteria, 0),
                BoardsText.plural(DesignR.plurals.boards_card_files, 0),
                BoardsText(DesignR.string.boards_no_security)
            ),
            state.cards.single().counts
        )
    }

    @Test
    fun `no boards shows the empty state`() = runTest(main) {
        viewModel.start()
        runCurrent()
        source.lists.single().answer(emptyList())
        runCurrent()

        assertEquals(BoardsContent.EMPTY, state.content)
        assertEquals(listOf(BoardsItem.EMPTY), state.items)
        assertTrue(source.columns.isEmpty())
    }

    @Test
    fun `offline reads cached columns`() = runTest(main) {
        val saved = Boards.page(board = Boards.api)
        source.savedBoards = CachedBoards(Boards.all, Boards.NOW.minusSeconds(600))
        source.savedColumns[Boards.api.id to BoardColumn.BACKLOG] = CachedColumn(saved, Boards.NOW.minusSeconds(900))
        viewModel.start()
        runCurrent()
        source.lists.single().fail()
        runCurrent()
        lastColumn.fail()
        runCurrent()

        assertEquals(saved, state.page)
        assertEquals(Boards.NOW.minusSeconds(900), state.offlineSince)
        assertEquals(BoardsItem.OFFLINE, state.items.first())
        assertTrue(BoardsItem.CARDS in state.items)
    }

    @Test
    fun `offline with nothing saved says so`() = runTest(main) {
        viewModel.start()
        runCurrent()
        source.lists.single().fail()
        runCurrent()

        assertEquals(listOf(BoardsItem.NOTHING_SAVED), state.items)
    }

    @Test
    fun `the chosen chip shows the page total`() = runTest(main) {
        opened(Boards.page(cards = Boards.cards(2), total = 15))

        assertEquals(15, state.chips.first().count)
        assertEquals(3, state.chips[1].count)
    }

    @Test
    fun `an older answer never replaces a newer count`() = runTest(main) {
        opened(Boards.page())
        source.network.value = false
        runCurrent()
        source.network.value = true
        runCurrent()
        val olderList = source.lists.last()
        viewModel.select(BoardColumn.READY)
        runCurrent()
        lastColumn.answer(Boards.page(cards = Boards.cards(5), column = BoardColumn.READY, total = 5))
        runCurrent()
        olderList.answer(Boards.all)
        runCurrent()

        assertEquals(5, state.chips[1].count)
    }

    @Test
    fun `a newer list replaces an older page total`() = runTest(main) {
        opened(Boards.page(cards = Boards.cards(2), total = 15))
        source.network.value = false
        runCurrent()
        source.network.value = true
        runCurrent()
        source.lists.last().answer(Boards.all)
        runCurrent()

        assertEquals(14, state.chips.first().count)
    }

    @Test
    fun `Show more loads the next page`() = runTest(main) {
        opened(Boards.page(cards = Boards.cards(100), total = 150, nextPage = 2))
        assertTrue(state.canShowMore)
        assertEquals(BoardsItem.SHOW_MORE, state.items.last())

        viewModel.showMore()
        runCurrent()
        assertFalse(state.canShowMore)
        assertEquals(2, lastColumn.page)
        lastColumn.answer(Boards.page(cards = Boards.cards(50, from = 101), page = 2, total = 150))
        runCurrent()

        assertEquals(150, state.cards.size)
        assertFalse(state.showsMore)
    }

    @Test
    fun `exactly 100 cards offer no Show more`() = runTest(main) {
        opened(Boards.page(cards = Boards.cards(100), total = 100))

        assertEquals(100, state.cards.size)
        assertFalse(state.showsMore)
        assertEquals(BoardsItem.CARDS, state.items.last())
    }

    @Test
    fun `a failed Show more keeps the cards and offers it again`() = runTest(main) {
        opened(Boards.page(cards = Boards.cards(100), total = 150, nextPage = 2))
        viewModel.showMore()
        runCurrent()
        lastColumn.fail()
        runCurrent()

        assertEquals(100, state.cards.size)
        assertTrue(state.canShowMore)
    }

    @Test
    fun `a changed total reads again from page 1`() = runTest(main) {
        opened(Boards.page(cards = Boards.cards(100), total = 150, nextPage = 2))
        viewModel.showMore()
        runCurrent()
        lastColumn.answer(Boards.page(cards = Boards.cards(51, from = 101), page = 2, total = 151))
        runCurrent()

        assertEquals(1, lastColumn.page)
        assertEquals(BoardsItem.COLUMN_LOADING, state.items.last())
        lastColumn.answer(Boards.page(cards = Boards.cards(100), total = 151, nextPage = 2))
        runCurrent()
        assertEquals(100, state.cards.size)
        assertEquals(151, state.chips.first().count)
    }

    @Test
    fun `a gone board forgets its cache`() = runTest(main) {
        listed()
        val gone = lastColumn
        gone.gone()
        runCurrent()

        assertTrue(state.boardGone)
        assertEquals(BoardsItem.GONE, state.items.first())
        assertFalse(state.sections.orEmpty().any { section -> section.boards.any { it.id == Boards.api.id } })
        assertEquals(Boards.web.id, state.boardId)
        assertEquals(Boards.web.id, lastColumn.boardId)
        viewModel.closeGone()
        assertFalse(BoardsItem.GONE in state.items)
    }

    @Test
    fun `a list that set out before the 404 never brings the board back`() = runTest(main) {
        listed()
        source.network.value = false
        runCurrent()
        source.network.value = true
        runCurrent()
        val older = source.lists.last()
        source.columns.first().gone()
        runCurrent()
        older.answer(Boards.all)
        runCurrent()

        assertFalse(state.sections.orEmpty().any { section -> section.boards.any { it.id == Boards.api.id } })
    }

    @Test
    fun `an empty column says Nothing in it`() = runTest(main) {
        opened(Boards.page(cards = emptyList(), goals = emptyList()))

        assertEquals(BoardsItem.COLUMN_EMPTY, state.items.last())
        assertEquals(
            BoardsText(DesignR.string.boards_column_empty, listOf(BoardsText(DesignR.string.boards_column_backlog))),
            state.emptyText
        )
    }

    @Test
    fun `Done shows no count`() = runTest(main) {
        opened(Boards.page())
        viewModel.select(BoardColumn.DONE)
        runCurrent()
        lastColumn.answer(Boards.page(cards = Boards.cards(100), column = BoardColumn.DONE, total = 128, nextPage = 2))
        runCurrent()

        assertNull(state.chips.last().count)
        assertTrue(state.chips.last().chosen)
        assertTrue(BoardsItem.DONE_LINE in state.items)
        assertFalse(state.cards.first().checkable)
    }

    @Test
    fun `a read-only board shows the Read-only pill`() = runTest(main) {
        listed()
        viewModel.choose(Boards.shared.id)
        runCurrent()
        lastColumn.answer(Boards.page(board = Boards.shared))
        runCurrent()

        assertEquals(true, state.picker?.readOnly)
        assertFalse(state.showsChecks)
        viewModel.toggle(Boards.export.id)
        assertEquals(emptySet<Int>(), state.picked)
    }

    @Test
    fun `a board the person may change ticks a Backlog card`() = runTest(main) {
        opened(Boards.page())
        assertEquals(false, state.picker?.readOnly)

        viewModel.toggle(Boards.export.id)
        assertEquals(setOf(Boards.export.id), state.picked)
        assertTrue(state.cards.first().picked)
        viewModel.toggle(Boards.export.id)
        assertEquals(emptySet<Int>(), state.picked)
    }

    @Test
    fun `keeps parent_id and the goals list`() = runTest(main) {
        opened(Boards.page(cards = listOf(Boards.export) + Boards.cards(99), total = 101, nextPage = 2))
        assertEquals(900, state.page?.cards?.first()?.parentId)
        assertEquals(listOf(Boards.goal), state.page?.goals)

        viewModel.showMore()
        runCurrent()
        val other = Boards.goal.copy(id = 901, identifier = "G89")
        val onPage2 = Boards.captured.copy(parentId = 901)
        lastColumn.answer(
            Boards.page(cards = listOf(onPage2), page = 2, total = 101, goals = listOf(Boards.goal, other))
        )
        runCurrent()

        assertEquals(listOf(Boards.goal, other), state.page?.goals)
        assertEquals(901, state.page?.cards?.last()?.parentId)
    }

    @Test
    fun `column counts never count goals`() = runTest(main) {
        opened(Boards.page(cards = Boards.goalsPage().cards, goals = Boards.goalsPage().goals, total = 5))

        assertEquals(7, state.rows.size)
        assertEquals(listOf(5, 3, 2, 1, null), state.chips.map { chip -> chip.count })
    }

    @Test
    fun `a later page's task joins its goal's group with the later counts`() = runTest(main) {
        val first = Boards.cards(1, from = 40, parentId = Boards.seats.id)
        opened(Boards.page(cards = first, total = 2, nextPage = 2, goals = listOf(Boards.seats)))
        viewModel.showMore()
        runCurrent()
        val newer = Boards.seats.copy(done = 2)
        val second = Boards.cards(1, from = 41, parentId = Boards.seats.id)
        lastColumn.answer(Boards.page(cards = second, page = 2, total = 2, goals = listOf(newer)))
        runCurrent()

        assertEquals(
            listOf("goal-901", "card-40", "card-41"),
            state.rows.map { row -> row.key }
        )
        assertEquals(BoardColumnRow.Goal(BoardGoalContent.of(newer, UNPICKED)), state.rows.first())
    }

    @Test
    fun `an older column answer does not rebuild the groups`() = runTest(main) {
        opened(Boards.page())
        viewModel.select(BoardColumn.READY)
        runCurrent()
        val older = lastColumn
        viewModel.select(BoardColumn.BACKLOG)
        runCurrent()
        lastColumn.answer(Boards.goalsPage())
        runCurrent()
        older.answer(Boards.page(column = BoardColumn.READY))
        runCurrent()

        assertEquals(false, older.shown)
        assertEquals(
            listOf(BoardGoalContent.of(Boards.seats, UNPICKED), BoardGoalContent.of(Boards.longGoal, UNPICKED)),
            state.rows.filterIsInstance<BoardColumnRow.Goal>().map { row -> row.goal }
        )
    }

    @Test
    fun `a column change drops the goals`() = runTest(main) {
        opened(Boards.page())
        viewModel.select(BoardColumn.READY)
        runCurrent()
        assertEquals(emptyList<BoardColumnRow>(), state.rows)

        lastColumn.answer(Boards.page(column = BoardColumn.READY, goals = emptyList()))
        runCurrent()

        assertEquals(
            listOf(BoardColumnRow.Task(state.cards[0], false), BoardColumnRow.Task(state.cards[1], false)),
            state.rows
        )
    }

    @Test
    fun `another column shows its own card for a goal whose tasks span two columns`() = runTest(main) {
        opened(Boards.goalsPage())
        viewModel.select(BoardColumn.READY)
        runCurrent()
        lastColumn.answer(
            Boards.page(
                cards = Boards.cards(1, from = 2716, parentId = Boards.seats.id),
                column = BoardColumn.READY,
                goals = listOf(Boards.seats)
            )
        )
        runCurrent()

        assertEquals(listOf("goal-901", "card-2716"), state.rows.map { row -> row.key })
    }

    @Test
    fun `a refresh rebuilds the groups from the new page`() = runTest(main) {
        opened(Boards.goalsPage())
        source.network.value = false
        runCurrent()
        source.network.value = true
        runCurrent()
        source.lists.last().answer(Boards.all)
        runCurrent()
        lastColumn.answer(Boards.page(cards = Boards.goalsPage().cards, goals = listOf(Boards.seats)))
        runCurrent()

        assertEquals(
            listOf("card-2701", "goal-901", "card-2715", "card-2716", "card-2720", "card-2719"),
            state.rows.map { row -> row.key }
        )
    }

    @Test
    fun `tapping a card opens its task on its board`() = runTest(main) {
        opened(Boards.page())
        viewModel.open(Boards.export.id)

        assertEquals(BoardsEffect.Open(TaskTarget(Boards.export.id, Boards.web.id)), viewModel.requests.first())
    }

    @Test
    fun `Now's Open Backlog shows that board's Backlog`() = runTest(main) {
        listed()
        viewModel.select(BoardColumn.READY)
        runCurrent()
        viewModel.openBacklog(Boards.web.id)
        runCurrent()

        assertEquals(Boards.web.id, state.boardId)
        assertEquals(BoardColumn.BACKLOG, state.column)
        assertEquals(Boards.web.id to BoardColumn.BACKLOG, lastColumn.boardId to lastColumn.column)
    }

    @Test
    fun `a link's board shows on the column that showed`() = runTest(main) {
        listed()
        viewModel.select(BoardColumn.READY)
        runCurrent()

        viewModel.openBoard(Boards.web.id)
        runCurrent()

        assertEquals(Boards.web.id, state.boardId)
        assertEquals(Boards.web.id to BoardColumn.READY, lastColumn.boardId to lastColumn.column)
        assertEquals(1, source.lists.size)
    }

    @Test
    fun `a link's board opens when it came before the boards did`() = runTest(main) {
        viewModel.openBoard(Boards.web.id)
        listed()

        assertEquals(Boards.web.id, state.boardId)
        assertEquals(Boards.web.id, lastColumn.boardId)
    }

    @Test
    fun `a link's board the shown list leaves out opens once the boards are read again`() = runTest(main) {
        listed(Boards.all.filterNot { board -> board.id == Boards.web.id })

        viewModel.openBoard(Boards.web.id)
        runCurrent()
        assertNull("the older list hides until the new one comes", state.sections)
        source.lists.last().answer(Boards.all)
        runCurrent()

        assertEquals(2, source.lists.size)
        assertEquals(Boards.web.id, state.boardId)
        assertEquals(Boards.web.id, lastColumn.boardId)
    }

    @Test
    fun `a link's board neither the shown list nor the next one holds leaves the first board`() = runTest(main) {
        val others = Boards.all.filterNot { board -> board.id == Boards.web.id }
        listed(others)

        viewModel.openBoard(Boards.web.id)
        runCurrent()
        source.lists.last().answer(others)
        runCurrent()

        assertEquals(2, source.lists.size)
        assertEquals(Boards.api.id, state.boardId)
    }

    @Test
    fun `a link's board that was gone before shows again when the server lists it`() = runTest(main) {
        listed()
        lastColumn.gone()
        runCurrent()

        viewModel.openBoard(Boards.api.id)
        runCurrent()
        source.lists.last().answer(Boards.all)
        runCurrent()

        assertEquals(Boards.api.id, state.boardId)
        assertFalse(state.boardGone)
    }

    @Test
    fun `a sign-out drops the answers in flight`() = runTest(main) {
        viewModel.start()
        runCurrent()
        val list = source.lists.single()
        viewModel.forget()
        list.answer(Boards.all)
        runCurrent()

        assertEquals(false, list.shown)
        assertEquals(BoardsUiState(), state)
    }

    @Test
    fun `the network coming back loads again`() = runTest(main) {
        listed()
        source.network.value = false
        runCurrent()
        assertTrue(state.isOffline)
        source.network.value = true
        runCurrent()

        assertEquals(2, source.lists.size)
    }

    /** Starts the screen and answers the boards list; the chosen board's column read is left waiting. */
    private fun TestScope.listed(boards: List<Board> = Boards.all) {
        viewModel.start()
        runCurrent()
        source.lists.single().answer(boards)
        runCurrent()
    }

    /** Starts the screen on the Web app board's Backlog and answers it with [page]. */
    private fun TestScope.opened(page: ColumnPage) {
        listed()
        viewModel.choose(Boards.web.id)
        runCurrent()
        lastColumn.answer(page)
        runCurrent()
    }

    private companion object {
        // A Backlog goal on a board the person can move shows its check, unpicked.
        val UNPICKED = BoardGoalCheck(picked = false, enabled = true)
    }
}
