package com.stridelikeaboss.feature.boards

import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.stridelikeaboss.core.data.Board
import com.stridelikeaboss.core.data.BoardColumn
import com.stridelikeaboss.core.data.BoardLoad
import com.stridelikeaboss.core.data.BoardSource
import com.stridelikeaboss.core.data.ColumnLoad
import com.stridelikeaboss.core.data.ColumnPage
import com.stridelikeaboss.core.data.PromoteResult
import dagger.Lazy
import dagger.hilt.android.lifecycle.HiltViewModel
import java.time.Instant
import javax.inject.Inject
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.launch

/**
 * Holds the Boards screen: the boards list, then the chosen column page by
 * page, from the server, else the cache. One ask counter numbers list and
 * page requests alike, so only the latest answer of each shows and a count
 * never goes back to an older one; a sign-out drops every answer in flight.
 */
@HiltViewModel
public class BoardsViewModel @Inject internal constructor(
    private val source: Lazy<BoardSource>,
    private val savedState: SavedStateHandle = SavedStateHandle()
) : ViewModel(),
    BoardsSession {
    private val state = MutableStateFlow(restored())
    internal val uiState: StateFlow<BoardsUiState> = state.asStateFlow()

    /** What shows; each change keeps the board, the picks and the switch in [savedState] for a process restart. */
    private var current: BoardsUiState
        get() = state.value
        set(value) {
            state.value = value
            savedState[SAVED_BOARD] = value.boardId
            savedState[SAVED_PICKED] = ArrayList(value.picked)
            savedState[SAVED_GOALS] = ArrayList(value.pickedGoals)
            savedState[SAVED_GOAL_OF] = HashMap(value.pickedGoalOf)
            savedState[SAVED_REVIEW] = value.needsReview
        }

    private val effects = Channel<BoardsEffect>(Channel.BUFFERED)

    /** The tasks to open, once each. */
    internal val requests: Flow<BoardsEffect> = effects.receiveAsFlow()

    private val totals = BoardColumnTotals()

    /** The boards a 404 took away, by the ask that found it, so an older list never brings one back. */
    private val goneBoards = mutableMapOf<Int, Int>()
    private var ask = 0
    private var listAsk = 0
    private var columnAsk = 0

    /** Bumped on leaving a board or column, so a promote that set out before is answered but not shown. */
    private var promoteAsk = 0
    private var session = 0
    private var following: Job? = null

    override fun start() {
        val asked = session
        if (following == null) following = viewModelScope.launch { follow(asked) }
        viewModelScope.launch { refresh(asked) }
    }

    override fun forget() {
        session += 1
        following?.cancel()
        following = null
        goneBoards.clear()
        totals.clear()
        current = BoardsUiState()
    }

    override fun openBacklog(boardId: Int) {
        choose(boardId, BoardColumn.BACKLOG)
    }

    /**
     * Chooses the board a link names, on the column that shows. The list shown
     * can be older than the board, and a chosen board it leaves out would lose
     * to the first one, so then the boards are read again before any shows.
     */
    override fun openBoard(boardId: Int) {
        val sections = state.value.sections
        val listed = sections == null || sections.any { section -> section.boards.any { board -> board.id == boardId } }
        if (!listed) current = state.value.copy(sections = null)
        choose(boardId)
        val asked = session
        if (!listed) viewModelScope.launch { refresh(asked) }
    }

    internal fun choose(boardId: Int) {
        choose(boardId, state.value.column)
    }

    internal fun select(column: BoardColumn) {
        val boardId = state.value.boardId ?: return
        choose(boardId, column)
    }

    internal fun openMenu() {
        current = state.value.copy(menuOpen = true)
    }

    internal fun closeMenu() {
        current = state.value.copy(menuOpen = false)
    }

    internal fun closeGone() {
        current = state.value.copy(boardGone = false)
    }

    /**
     * Ticks or clears a Backlog card's check, which only a board the person
     * may change draws; a new pick stops at [PICK_LIMIT], as many ids as one
     * promote takes, a task its picked goal holds stays on, and none changes
     * while a promote is on its way.
     */
    internal fun toggle(cardId: Int) {
        val shown = state.value
        val card = shown.page?.cards?.find { it.id == cardId }
        val goalId = card?.parentId
        val heldByGoal = goalId != null && goalId in shown.pickedGoals
        if (!shown.showsChecks || !shown.canPick(cardId) || heldByGoal) return
        current = if (cardId in shown.picked) {
            shown.copy(picked = shown.picked - cardId, pickedGoalOf = shown.pickedGoalOf - cardId)
        } else {
            val goalOf = if (goalId == null) shown.pickedGoalOf else shown.pickedGoalOf + (cardId to goalId)
            shown.copy(picked = shown.picked + cardId, pickedGoalOf = goalOf)
        }
    }

    /**
     * Ticks or clears a goal's check (W3040), for a goal the column's page
     * names: a picked goal takes in its picked tasks, which then count as the
     * goal, and clearing it leaves its tasks unpicked, as iOS W3034 does.
     */
    internal fun toggleGoal(goalId: Int) {
        val shown = state.value
        val named = shown.page?.goals.orEmpty().any { goal -> goal.id == goalId }
        if (!shown.showsChecks || !named || !shown.canPickGoal(goalId)) return
        if (goalId in shown.pickedGoals) {
            current = shown.copy(pickedGoals = shown.pickedGoals - goalId)
            return
        }
        val under = shown.pickedUnder(goalId)
        current = shown.copy(
            picked = shown.picked - under,
            pickedGoals = shown.pickedGoals + goalId,
            pickedGoalOf = shown.pickedGoalOf - under
        )
    }

    internal fun setReview(needsReview: Boolean) {
        if (state.value.promoting) return
        current = state.value.copy(needsReview = needsReview)
    }

    /** Clears the picks and the switch, except while a promote is on its way. */
    internal fun clear() {
        if (state.value.promoting) return
        current = state.value.unpicked().copy(needsReview = false)
    }

    internal fun closeNotice() {
        current = state.value.copy(notice = null)
    }

    /**
     * Moves the picks to Ready in the column's order, a pick from a page no
     * longer shown last. A move clears the picks and the switch; a refusal
     * keeps them for another try. Either way the boards and the column are
     * read again, and an answer that set out before another board was chosen
     * is not shown.
     */
    internal fun move() {
        val shown = state.value
        val boardId = shown.boardId ?: return
        if (!shown.canMove) return
        val shownIds = shown.page?.cards.orEmpty().map { card -> card.id }
        val shownGoals = shown.page?.goals.orEmpty().map { goal -> goal.id }
        val ids = PromoteIds(inOrder(shownIds, shown.picked), inOrder(shownGoals, shown.pickedGoals))
        val asked = session
        val started = promoteAsk
        current = shown.copy(promoting = true, notice = null)
        viewModelScope.launch { promote(asked, started, boardId, ids, shown.needsReview) }
    }

    private suspend fun promote(asked: Int, started: Int, boardId: Int, ids: PromoteIds, needsReview: Boolean) {
        val result = source.get().promote(boardId, ids.taskIds, ids.goalIds, needsReview)
        if (asked != session) return
        val answered = state.value.copy(promoting = false)
        if (started != promoteAsk) {
            current = answered
            return
        }
        current = when (result) {
            is PromoteResult.Moved ->
                answered.unpicked().copy(needsReview = false, notice = PromoteNotice.of(result))

            else -> answered.copy(notice = PromoteNotice.of(result))
        }
        refresh(asked)
    }

    internal fun open(cardId: Int) {
        val boardId = state.value.boardId ?: return
        effects.trySend(BoardsEffect.Open(TaskTarget(cardId, boardId)))
    }

    /** Show more: the column's next page, added under the cards; a changed total reads the column again. */
    internal fun showMore() {
        val shown = state.value
        val page = shown.page ?: return
        val next = page.nextPage ?: return
        if (shown.loadingMore) return
        val asked = session
        val started = nextAsk()
        columnAsk = started
        current = shown.copy(loadingMore = true)
        viewModelScope.launch { more(asked, started, page, next) }
    }

    private fun choose(boardId: Int, column: BoardColumn) {
        val shown = state.value
        if (shown.boardId == boardId && shown.column == column && shown.page != null) {
            current = shown.copy(menuOpen = false)
            return
        }
        columnAsk = nextAsk()
        val moved = shown.boardId != boardId || shown.column != column
        val kept = if (moved) leave(shown) else shown
        current = withTotal(
            kept.copy(
                boardId = boardId,
                column = column,
                page = null,
                pageFetchedAt = null,
                columnFailed = false,
                loadingMore = false,
                boardGone = false,
                menuOpen = false
            )
        )
        val asked = session
        if (shown.sections != null) viewModelScope.launch { loadColumn(asked) }
    }

    private suspend fun refresh(asked: Int) {
        loadBoards(asked)
        if (asked == session) loadColumn(asked)
    }

    private suspend fun loadBoards(asked: Int) {
        val started = nextAsk()
        listAsk = started
        val result = source.get().boards { boards, fetchedAt ->
            val latest = asked == session && started == listAsk
            if (latest) showBoards(boards, fetchedAt, started)
            latest
        }
        if (asked != session || started != listAsk || result == BoardLoad.Loaded) return
        current = state.value.copy(listFailed = true)
        if (state.value.sections != null) return
        val saved = source.get().cachedBoards() ?: return
        if (asked != session || started != listAsk || state.value.sections != null) return
        showSections(saved.boards, saved.fetchedAt)
        current = state.value.copy(listFailed = true)
    }

    private fun showBoards(boards: List<Board>, fetchedAt: Instant, started: Int) {
        totals.showList(started)
        val kept = boards.filterNot { board -> goneBoards[board.id]?.let { gone -> started < gone } == true }
        showSections(kept, fetchedAt)
    }

    private fun showSections(boards: List<Board>, fetchedAt: Instant) {
        val sections = BoardSections.of(boards)
        val shown = state.value
        val listed = sections.flatMap { section -> section.boards }
        val chosen = shown.boardId?.takeIf { id -> listed.any { board -> board.id == id } }
            ?: listed.firstOrNull()?.id
        val moved = chosen != shown.boardId
        if (moved) columnAsk = nextAsk()
        val next = (if (moved) leave(shown) else shown).copy(
            sections = sections,
            boardsFetchedAt = fetchedAt,
            listFailed = false,
            boardId = chosen,
            page = shown.page.takeUnless { moved },
            pageFetchedAt = shown.pageFetchedAt.takeUnless { moved }
        )
        // A board the person may now only read keeps no picks.
        current = withTotal(if (next.showsChecks) next else next.unpicked())
    }

    /** Another board or column: the picks, the switch and the notice belong to the one left, and its promote's answer is not shown. */
    private fun leave(shown: BoardsUiState): BoardsUiState {
        promoteAsk += 1
        return shown.unpicked().copy(needsReview = false, notice = null)
    }

    private suspend fun loadColumn(asked: Int) {
        val shown = state.value
        val boardId = shown.boardId ?: return
        val column = shown.column
        val started = nextAsk()
        columnAsk = started
        val result = source.get().column(boardId, column, FIRST_PAGE) { page, fetchedAt ->
            val latest = asked == session && started == columnAsk
            if (latest) showPage(page, fetchedAt, started)
            latest
        }
        if (asked != session || started != columnAsk) return
        when (result) {
            ColumnLoad.Loaded -> Unit
            ColumnLoad.Gone -> gone(asked, boardId)
            ColumnLoad.Failed -> failColumn(asked, started, boardId, column)
        }
    }

    /** A whole column, one page with no next, lets go of the picks it no longer holds. */
    private fun showPage(page: ColumnPage, fetchedAt: Instant, started: Int) {
        totals.record(page.total, page.column, page.boardId, started)
        val shown = state.value
        val kept = if (page.nextPage == null) shown.keepingOnly(page) else shown
        current = withTotal(
            kept.copy(page = page, pageFetchedAt = fetchedAt, columnFailed = false, loadingMore = false).absorbed()
        )
    }

    /** A failure keeps the cards that show; with none, the cache's first page shows, marked offline. */
    private suspend fun failColumn(asked: Int, started: Int, boardId: Int, column: BoardColumn) {
        current = state.value.copy(columnFailed = true, loadingMore = false)
        if (state.value.page != null) return
        val saved = source.get().cachedColumn(boardId, column) ?: return
        if (asked != session || started != columnAsk || state.value.page != null) return
        current = state.value.copy(page = saved.page, pageFetchedAt = saved.fetchedAt).absorbed()
    }

    /**
     * The board is no longer the person's: it leaves the picker with a notice,
     * and the next board shows. A list asked for before this 404 came back
     * never brings it back.
     */
    private suspend fun gone(asked: Int, boardId: Int) {
        val found = nextAsk()
        goneBoards[boardId] = found
        val shown = state.value
        val sections = shown.sections.orEmpty()
            .map { section -> section.copy(boards = section.boards.filterNot { board -> board.id == boardId }) }
            .filter { section -> section.boards.isNotEmpty() }
        val next = sections.firstOrNull()?.boards?.firstOrNull()?.id
        columnAsk = nextAsk()
        current = withTotal(
            leave(shown).copy(
                sections = sections,
                boardId = next,
                page = null,
                pageFetchedAt = null,
                columnFailed = false,
                loadingMore = false,
                boardGone = true,
                menuOpen = false
            )
        )
        if (next != null) loadColumn(asked)
    }

    private suspend fun more(asked: Int, started: Int, page: ColumnPage, next: Int) {
        var changed = false
        val result = source.get().column(page.boardId, page.column, next) { more, _ ->
            val latest = asked == session && started == columnAsk
            if (latest) changed = !append(more, started)
            latest
        }
        if (asked != session || started != columnAsk) return
        when {
            changed -> reread(asked)
            result == ColumnLoad.Gone -> gone(asked, page.boardId)
            result == ColumnLoad.Failed -> current = state.value.copy(loadingMore = false)
            else -> Unit
        }
    }

    /** Adds [more] under the cards when the column's total held, and says whether it did. */
    private fun append(more: ColumnPage, started: Int): Boolean {
        val shown = state.value
        val page = shown.page ?: return true
        totals.record(more.total, more.column, more.boardId, started)
        if (more.total != page.total) return false
        val ids = page.cards.mapTo(mutableSetOf()) { card -> card.id }
        val merged = page.copy(
            cards = page.cards + more.cards.filterNot { card -> card.id in ids },
            // A goal both pages name keeps the later page's counts, as iOS does (W3039).
            goals = (page.goals + more.goals).associateBy { goal -> goal.id }.values.toList(),
            page = more.page,
            nextPage = more.nextPage
        )
        current = withTotal(shown.copy(page = merged, loadingMore = false).absorbed())
        return true
    }

    /** The column changed under its pages: drop them and read it again from page 1. */
    private suspend fun reread(asked: Int) {
        current = withTotal(state.value.copy(page = null, pageFetchedAt = null, loadingMore = false))
        loadColumn(asked)
    }

    private suspend fun follow(asked: Int) {
        source.get().online().collect { online ->
            if (asked != session) return@collect
            val cameBack = online && !state.value.online
            current = state.value.copy(online = online)
            if (cameBack) viewModelScope.launch { refresh(asked) }
        }
    }

    private fun withTotal(shown: BoardsUiState): BoardsUiState {
        val boardId = shown.boardId ?: return shown.copy(chosenTotal = null)
        return shown.copy(chosenTotal = totals.total(boardId, shown.column))
    }

    private fun nextAsk(): Int {
        ask += 1
        return ask
    }

    /** The board, picks and switch a process restart kept, with the rest loading again. */
    private fun restored(): BoardsUiState = BoardsUiState(
        boardId = savedState.get<Int>(SAVED_BOARD),
        picked = savedState.get<ArrayList<Int>>(SAVED_PICKED).orEmpty().toSet(),
        pickedGoals = savedState.get<ArrayList<Int>>(SAVED_GOALS).orEmpty().toSet(),
        pickedGoalOf = savedState.get<HashMap<Int, Int>>(SAVED_GOAL_OF).orEmpty(),
        needsReview = savedState.get<Boolean>(SAVED_REVIEW) == true
    )

    /** The ids one promote sends: the loose tasks, and the goals the server expands. */
    private class PromoteIds(val taskIds: List<Int>, val goalIds: List<Int>)

    internal companion object {
        private const val FIRST_PAGE = 1

        /** The most ids one promote takes, as the API caps `task_ids` and `goal_ids` together. */
        const val PICK_LIMIT = 100
        private const val SAVED_BOARD = "boards.board"
        private const val SAVED_PICKED = "boards.picked"
        private const val SAVED_GOALS = "boards.goals"
        private const val SAVED_GOAL_OF = "boards.goalOf"
        private const val SAVED_REVIEW = "boards.review"
    }
}

/** What the Boards screen asks of its host, once each. */
internal sealed interface BoardsEffect {
    /** The host opens the task [target] names. */
    data class Open(val target: TaskTarget) : BoardsEffect
}
