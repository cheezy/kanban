package com.stridelikeaboss.feature.capture

import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.data.Board
import com.stridelikeaboss.core.data.BoardGroup
import com.stridelikeaboss.core.designsystem.R as DesignR
import java.text.Collator

/** One group of the board menu: its heading and its boards in order, the chosen one marked. */
@Immutable
internal data class CaptureSection(val heading: CaptureText, val rows: List<CaptureBoardRow>)

/** A board the menu offers. */
@Immutable
internal data class CaptureBoardRow(val boardId: Int, val name: String, val chosen: Boolean)

/** How the board menu files the boards, as the Boards picker and the iOS app do. */
internal object CaptureSections {
    /**
     * Workspaces by name in the reader's language, then Personal, then Shared;
     * boards by name within each, ties by id, and no group left empty.
     */
    fun of(boards: List<Board>, chosen: Int?, collator: Collator = Collator.getInstance()): List<CaptureSection> {
        val byName = compareBy<Board, String>(collator) { board -> board.name }.thenBy { board -> board.id }
        val grouped = boards.groupBy { board -> board.group }
        val workspaces = grouped.keys
            .filterIsInstance<BoardGroup.Workspace>()
            .sortedWith(
                compareBy<BoardGroup.Workspace, String>(collator) { space ->
                    space.name
                }.thenBy { space -> space.id }
            )
        val order = workspaces + listOf(BoardGroup.Personal, BoardGroup.Shared)
        return order.mapNotNull { group ->
            grouped[group]?.let { members ->
                val rows = members.sortedWith(byName).map { board ->
                    CaptureBoardRow(board.id, board.name, board.id == chosen)
                }
                CaptureSection(heading(group), rows)
            }
        }
    }

    private fun heading(group: BoardGroup): CaptureText = when (group) {
        is BoardGroup.Workspace -> CaptureText.verbatim(group.name)
        BoardGroup.Personal -> CaptureText(DesignR.string.boards_group_personal)
        BoardGroup.Shared -> CaptureText(DesignR.string.boards_group_shared)
    }
}
