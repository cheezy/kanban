package com.stridelikeaboss.feature.capture

import androidx.annotation.DrawableRes
import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.data.Board
import com.stridelikeaboss.core.data.CaptureKind
import com.stridelikeaboss.core.data.CaptureResult
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.StatusTone

/**
 * The New task sheet: the boards the person can change, the form, and what
 * the last load and save said. The boards are known once [answered]; a load
 * with no answer from the server or the device sets [loadFailed].
 */
@Immutable
internal data class CaptureUiState(
    val open: Boolean = false,
    val boards: List<Board> = emptyList(),
    val boardId: Int? = null,
    val kind: CaptureKind = CaptureKind.WORK,
    val title: String = "",
    val about: String = "",
    /** The server's reason the title was refused, as it sent it. */
    val titleError: String? = null,
    val saving: Boolean = false,
    val notice: CaptureNotice? = null,
    /** A task was saved since the sheet opened, so Cancel reads Close. */
    val saved: Boolean = false,
    val answered: Boolean = false,
    val loadFailed: Boolean = false,
    val online: Boolean = true,
    val menuOpen: Boolean = false
) {
    /** A board is chosen, the title has more than blank space, the device is online and no save is on its way. */
    val canSave: Boolean get() = boardId != null && title.isNotBlank() && online && !saving

    /** The form takes no change while a save is on its way, so what was sent is what shows. */
    val canEdit: Boolean get() = !saving

    val readOnly: Boolean get() = saving

    val canDismiss: Boolean get() = !saving

    /** The board menu opens: there are boards and no save is on its way. */
    val canPickBoard: Boolean get() = boards.isNotEmpty() && !saving

    val sections: List<CaptureSection> get() = CaptureSections.of(boards, boardId)

    /** What the Board row shows beside its label: the chosen board, Loading while nothing is known, else nothing. */
    val boardValue: CaptureText
        get() {
            val chosen = boards.firstOrNull { board -> board.id == boardId }
            return when {
                chosen != null -> CaptureText.verbatim(chosen.name)
                answered || loadFailed -> CaptureText.verbatim("")
                else -> CaptureText(DesignR.string.capture_loading)
            }
        }

    val kinds: List<CaptureKindChip>
        get() = CaptureKind.entries.map { entry -> CaptureKindChip(entry, entry.label, entry == kind) }

    val dismissLabel: Int get() = if (saved) DesignR.string.shell_close else DesignR.string.capture_cancel

    /** The line saying no board can take a task: the boards are known and none can. */
    val noBoardsLine: Int? get() = if (answered && boards.isEmpty()) DesignR.string.capture_no_boards else null

    /** Why Save waits while the device is offline. */
    val offlineLine: Int? get() = if (online) null else DesignR.string.capture_needs_connection

    /** Why no board shows when neither the server nor the device had the boards. */
    val loadProblem: CaptureProblem?
        get() = when {
            !loadFailed || answered -> null
            online -> CaptureProblem.UNREACHABLE
            else -> CaptureProblem.NOTHING_SAVED
        }
}

/** What the sheet tells the shell once: a task was saved, so the Boards counts change, or the sheet closed. */
internal enum class CaptureEffect { SAVED, CLOSED }

/** A Work or Defect segment, its label and whether it is the one chosen. */
@Immutable
internal data class CaptureKindChip(val kind: CaptureKind, val label: Int, val selected: Boolean)

private val CaptureKind.label: Int
    get() = when (this) {
        CaptureKind.WORK -> DesignR.string.capture_work
        CaptureKind.DEFECT -> DesignR.string.capture_defect
    }

/** Why the boards could not be had: offline with none on the device, or the server out of reach, which offers Reload. */
internal enum class CaptureProblem(
    val text: Int,
    @param:DrawableRes val icon: Int,
    val tone: StatusTone,
    val reloads: Boolean
) {
    NOTHING_SAVED(DesignR.string.now_offline_nothing, DesignR.drawable.ic_offline, StatusTone.Doing, false),
    UNREACHABLE(DesignR.string.sign_in_network_error, DesignR.drawable.ic_warning, StatusTone.Blocked, true)
}

/** The closable notice after a save: the section 6.11 confirmation, or why the task was not saved. */
@Immutable
internal data class CaptureNotice(val text: CaptureText, val tone: StatusTone, @param:DrawableRes val icon: Int) {
    companion object {
        fun saved(board: String): CaptureNotice = CaptureNotice(
            CaptureText(DesignR.string.capture_saved, listOf(board)),
            StatusTone.Done,
            R.drawable.ic_capture_done
        )

        /** The problem notice for a refused save; a save and a refused title show none. */
        fun of(result: CaptureResult): CaptureNotice? = when (result) {
            CaptureResult.Saved, is CaptureResult.TitleRefused -> null
            CaptureResult.PlanRequired -> problem(DesignR.string.capture_plan_required)
            CaptureResult.Forbidden -> problem(DesignR.string.capture_forbidden)
            CaptureResult.BoardGone -> problem(DesignR.string.capture_board_gone)
            CaptureResult.NoBacklog -> problem(DesignR.string.capture_no_backlog)
            CaptureResult.BacklogFull -> problem(DesignR.string.capture_backlog_full)
            CaptureResult.Failed -> problem(DesignR.string.capture_failed)
        }

        private fun problem(text: Int): CaptureNotice =
            CaptureNotice(CaptureText(text), StatusTone.Blocked, DesignR.drawable.ic_warning)
    }
}
