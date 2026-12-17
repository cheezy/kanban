package com.stridelikeaboss.feature.boards

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.stridelikeaboss.core.data.Board
import com.stridelikeaboss.core.data.BoardColumn
import com.stridelikeaboss.core.data.BoardLoad
import com.stridelikeaboss.core.data.BoardSource
import com.stridelikeaboss.core.data.ColumnLoad
import com.stridelikeaboss.core.data.ColumnPage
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
public class BoardsViewModel @Inject internal constructor(private val source: Lazy<BoardSource>) :
    ViewModel(),
    BoardsSession {
    private val state = MutableStateFlow(BoardsUiState())
    internal val uiState: StateFlow<BoardsUiState> = state.asStateFlow()

    private val effects = Channel<BoardsEffect>(Channel.BUFFERED)

    /** The tasks to open, once each. */
    internal val requests: Flow<BoardsEffect> = effects.receiveAsFlow()

    private val totals = BoardColumnTotals()

    /** The boards a 404 took away, by the ask that found it, so an older list never brings one back. */
    private val goneBoards = mutableMapOf<Int, Int>()
    private var ask = 0
    private var listAsk = 0
    private var columnAsk = 0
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
        state.value = BoardsUiState()
    }

    override fun openBacklog(boardId: Int) {
        choose(boardId, BoardColumn.BACKLOG)
    }

    internal fun choose(boardId: Int) {
        choose(boardId, state.value.column)
    }

    internal fun select(column: BoardColumn) {
        val boardId = state.value.boardId ?: return
        choose(boardId, column)
    }

    internal fun openMenu() {
        state.value = state.value.copy(menuOpen = true)
    }

    internal fun closeMenu() {
        state.value = state.value.copy(menuOpen = false)
    }

    internal fun closeGone() {
        state.value = state.value.copy(boardGone = false)
    }

    /** Ticks or clears a Backlog card's check, which only a board the person may change draws. */
    internal fun toggle(cardId: Int) {
        val shown = state.value
        if (!shown.showsChecks) return
        val picked = if (cardId in shown.picked) shown.picked - cardId else shown.picked + cardId
        state.value = shown.copy(picked = picked)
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
        state.value = shown.copy(loadingMore = true)
        viewModelScope.launch { more(asked, started, page, next) }
    }

    private fun choose(boardId: Int, column: BoardColumn) {
        val shown = state.value
        if (shown.boardId == boardId && shown.column == column && shown.page != null) {
            state.value = shown.copy(menuOpen = false)
            return
        }
        columnAsk = nextAsk()
        state.value = withTotal(
            shown.copy(
                boardId = boardId,
                column = column,
                page = null,
                pageFetchedAt = null,
                columnFailed = false,
                loadingMore = false,
                boardGone = false,
                menuOpen = false,
                picked = emptySet()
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
            val current = asked == session && started == listAsk
            if (current) showBoards(boards, fetchedAt, started)
            current
        }
        if (asked != session || started != listAsk || result == BoardLoad.Loaded) return
        state.value = state.value.copy(listFailed = true)
        if (state.value.sections != null) return
        val saved = source.get().cachedBoards() ?: return
        if (asked != session || started != listAsk || state.value.sections != null) return
        showSections(saved.boards, saved.fetchedAt)
        state.value = state.value.copy(listFailed = true)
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
        state.value = withTotal(
            shown.copy(
                sections = sections,
                boardsFetchedAt = fetchedAt,
                listFailed = false,
                boardId = chosen,
                page = shown.page.takeUnless { moved },
                pageFetchedAt = shown.pageFetchedAt.takeUnless { moved },
                picked = if (moved) emptySet() else shown.picked
            )
        )
    }

    private suspend fun loadColumn(asked: Int) {
        val shown = state.value
        val boardId = shown.boardId ?: return
        val column = shown.column
        val started = nextAsk()
        columnAsk = started
        val result = source.get().column(boardId, column, FIRST_PAGE) { page, fetchedAt ->
            val current = asked == session && started == columnAsk
            if (current) showPage(page, fetchedAt, started)
            current
        }
        if (asked != session || started != columnAsk) return
        when (result) {
            ColumnLoad.Loaded -> Unit
            ColumnLoad.Gone -> gone(asked, boardId)
            ColumnLoad.Failed -> failColumn(asked, started, boardId, column)
        }
    }

    private fun showPage(page: ColumnPage, fetchedAt: Instant, started: Int) {
        totals.record(page.total, page.column, page.boardId, started)
        state.value = withTotal(
            state.value.copy(page = page, pageFetchedAt = fetchedAt, columnFailed = false, loadingMore = false)
        )
    }

    /** A failure keeps the cards that show; with none, the cache's first page shows, marked offline. */
    private suspend fun failColumn(asked: Int, started: Int, boardId: Int, column: BoardColumn) {
        state.value = state.value.copy(columnFailed = true, loadingMore = false)
        if (state.value.page != null) return
        val saved = source.get().cachedColumn(boardId, column) ?: return
        if (asked != session || started != columnAsk || state.value.page != null) return
        state.value = state.value.copy(page = saved.page, pageFetchedAt = saved.fetchedAt)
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
        state.value = withTotal(
            shown.copy(
                sections = sections,
                boardId = next,
                page = null,
                pageFetchedAt = null,
                columnFailed = false,
                loadingMore = false,
                boardGone = true,
                menuOpen = false,
                picked = emptySet()
            )
        )
        if (next != null) loadColumn(asked)
    }

    private suspend fun more(asked: Int, started: Int, page: ColumnPage, next: Int) {
        var changed = false
        val result = source.get().column(page.boardId, page.column, next) { more, _ ->
            val current = asked == session && started == columnAsk
            if (current) changed = !append(more, started)
            current
        }
        if (asked != session || started != columnAsk) return
        when {
            changed -> reread(asked)
            result == ColumnLoad.Gone -> gone(asked, page.boardId)
            result == ColumnLoad.Failed -> state.value = state.value.copy(loadingMore = false)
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
        val goalIds = page.goals.mapTo(mutableSetOf()) { goal -> goal.id }
        val merged = page.copy(
            cards = page.cards + more.cards.filterNot { card -> card.id in ids },
            goals = page.goals + more.goals.filterNot { goal -> goal.id in goalIds },
            page = more.page,
            nextPage = more.nextPage
        )
        state.value = withTotal(shown.copy(page = merged, loadingMore = false))
        return true
    }

    /** The column changed under its pages: drop them and read it again from page 1. */
    private suspend fun reread(asked: Int) {
        state.value = withTotal(state.value.copy(page = null, pageFetchedAt = null, loadingMore = false))
        loadColumn(asked)
    }

    private suspend fun follow(asked: Int) {
        source.get().online().collect { online ->
            if (asked != session) return@collect
            val cameBack = online && !state.value.online
            state.value = state.value.copy(online = online)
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

    private companion object {
        const val FIRST_PAGE = 1
    }
}

/** What the Boards screen asks of its host, once each. */
internal sealed interface BoardsEffect {
    /** The host opens the task [target] names. */
    data class Open(val target: TaskTarget) : BoardsEffect
}
