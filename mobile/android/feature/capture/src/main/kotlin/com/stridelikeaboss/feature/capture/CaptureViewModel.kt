package com.stridelikeaboss.feature.capture

import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.stridelikeaboss.core.data.Board
import com.stridelikeaboss.core.data.CaptureKind
import com.stridelikeaboss.core.data.CaptureLoad
import com.stridelikeaboss.core.data.CaptureResult
import com.stridelikeaboss.core.data.CaptureSource
import dagger.Lazy
import dagger.hilt.android.lifecycle.HiltViewModel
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
 * Holds the New task sheet: the boards the person can change, the form, kept
 * in [saved] through a rotation and a process restart, and one save at a time.
 * A session counter drops every answer that set out before a sign-out, and an
 * ask counter keeps only the latest boards list.
 */
@HiltViewModel
public class CaptureViewModel @Inject internal constructor(
    private val source: Lazy<CaptureSource>,
    private val saved: SavedStateHandle
) : ViewModel(),
    CaptureSession {
    private val state = MutableStateFlow(restored())
    internal val uiState: StateFlow<CaptureUiState> = state.asStateFlow()

    private var current: CaptureUiState
        get() = state.value
        set(value) {
            state.value = value
            keep(value)
        }

    private val effects = Channel<CaptureEffect>(Channel.BUFFERED)

    /** Each save, so the Boards counts are fetched again, and each close of the sheet, once each. */
    internal val requests: Flow<CaptureEffect> = effects.receiveAsFlow()

    /** The board the last save went to, as the source last said. */
    private var remembered: Int? = null
    private var session = 0
    private var asks = 0
    private var following: Job? = null

    /** Opens the sheet on an empty form; open already (a rotation), it keeps the form and loads only what it lacks. */
    internal fun open() {
        val shown = current
        if (!shown.open) current = CaptureUiState(open = true, online = shown.online)
        val asked = session
        if (following == null) following = viewModelScope.launch { follow(asked) }
        if (!shown.open || !shown.answered) load()
    }

    /** Asks for the boards again, from the server, else the device's copy. */
    internal fun load() {
        val asked = session
        asks += 1
        val ask = asks
        viewModelScope.launch {
            val answer = source.get().boards()
            val last = source.get().lastBoard()
            if (asked == session && ask == asks && current.open) show(answer, last)
        }
    }

    internal fun typeTitle(text: String) {
        if (!current.canEdit) return
        current = current.copy(title = text, titleError = null)
    }

    internal fun typeAbout(text: String) {
        if (!current.canEdit) return
        current = current.copy(about = text)
    }

    internal fun choose(kind: CaptureKind) {
        if (!current.canEdit) return
        current = current.copy(kind = kind)
    }

    internal fun openMenu() {
        if (!current.canPickBoard) return
        current = current.copy(menuOpen = true)
    }

    internal fun closeMenu() {
        current = current.copy(menuOpen = false)
    }

    internal fun choose(boardId: Int) {
        val shown = current
        if (!shown.canPickBoard || shown.boards.none { board -> board.id == boardId }) return
        current = shown.copy(boardId = boardId, menuOpen = false)
    }

    internal fun dismissNotice() {
        current = current.copy(notice = null)
    }

    /** Saves the task to the chosen board's Backlog; a save clears the fields for the next task and says where it went. */
    internal fun save() {
        val shown = current
        val boardId = shown.boardId ?: return
        if (!shown.canSave) return
        val name = shown.boards.first { board -> board.id == boardId }.name
        current = shown.copy(saving = true, notice = null, titleError = null, menuOpen = false)
        val asked = session
        viewModelScope.launch {
            val result = source.get().save(boardId, shown.kind, shown.title, shown.about)
            if (asked == session) settle(result, boardId, name)
        }
    }

    /** Cancel, Close or a swipe down: the sheet goes with its form, unless a save is on its way. */
    internal fun dismiss() {
        if (!current.canDismiss) return
        stop()
        current = CaptureUiState(online = current.online)
        effects.trySend(CaptureEffect.CLOSED)
    }

    override fun forget() {
        session += 1
        stop()
        current = CaptureUiState()
    }

    private fun show(answer: CaptureLoad, last: Int?) {
        remembered = last
        current = when (answer) {
            is CaptureLoad.Loaded -> settled(answer.boards)
            is CaptureLoad.Kept -> settled(answer.boards)
            CaptureLoad.Failed -> current.copy(loadFailed = true)
        }
    }

    private fun settled(boards: List<Board>): CaptureUiState =
        current.copy(boards = boards, boardId = selection(boards, current.boardId), answered = true, loadFailed = false)

    /** [chosen] while it is offered; otherwise the board last saved to, or the first in the menu's order. */
    private fun selection(boards: List<Board>, chosen: Int?): Int? {
        val ids = boards.map { board -> board.id }.toSet()
        val last = remembered
        return when {
            chosen != null && chosen in ids -> chosen
            last != null && last in ids -> last
            else -> CaptureSections.of(boards, null).firstOrNull()?.rows?.firstOrNull()?.boardId
        }
    }

    private fun settle(result: CaptureResult, boardId: Int, name: String) {
        val shown = current.copy(saving = false)
        current = when (result) {
            CaptureResult.Saved -> {
                remembered = boardId
                shown.copy(notice = CaptureNotice.saved(name), saved = true, title = "", about = "")
            }

            is CaptureResult.TitleRefused -> shown.copy(titleError = result.message)

            CaptureResult.Forbidden, CaptureResult.BoardGone -> dropped(shown, boardId, result)

            else -> shown.copy(notice = CaptureNotice.of(result))
        }
        if (result == CaptureResult.Saved) effects.trySend(CaptureEffect.SAVED)
    }

    /** The board can no longer take the person's tasks, so the menu drops it and another is chosen. */
    private fun dropped(shown: CaptureUiState, boardId: Int, result: CaptureResult): CaptureUiState {
        val boards = shown.boards.filterNot { board -> board.id == boardId }
        return shown.copy(boards = boards, boardId = selection(boards, null), notice = CaptureNotice.of(result))
    }

    private suspend fun follow(asked: Int) {
        source.get().online().collect { online ->
            if (asked != session) return@collect
            val cameBack = online && !current.online
            current = current.copy(online = online)
            if (cameBack && current.open) load()
        }
    }

    private fun stop() {
        asks += 1
        following?.cancel()
        following = null
    }

    private fun restored(): CaptureUiState = CaptureUiState(
        open = saved[OPEN] ?: false,
        boardId = saved[BOARD],
        kind = CaptureKind.entries.firstOrNull { entry -> entry.name == saved.get<String>(KIND) } ?: CaptureKind.WORK,
        title = saved[TITLE] ?: "",
        about = saved[ABOUT] ?: "",
        saved = saved[SAVED] ?: false
    )

    private fun keep(value: CaptureUiState) {
        saved[OPEN] = value.open
        saved[BOARD] = value.boardId
        saved[KIND] = value.kind.name
        saved[TITLE] = value.title
        saved[ABOUT] = value.about
        saved[SAVED] = value.saved
    }

    private companion object {
        const val OPEN = "capture_open"
        const val BOARD = "capture_board"
        const val KIND = "capture_kind"
        const val TITLE = "capture_title"
        const val ABOUT = "capture_about"
        const val SAVED = "capture_saved"
    }
}
