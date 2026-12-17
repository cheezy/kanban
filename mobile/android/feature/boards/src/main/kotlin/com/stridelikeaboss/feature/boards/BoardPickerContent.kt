package com.stridelikeaboss.feature.boards

import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.data.Board
import com.stridelikeaboss.core.data.BoardColumn
import com.stridelikeaboss.core.data.BoardGroup
import com.stridelikeaboss.core.designsystem.R as DesignR

/** The board picker's header: the chosen board's badge, name and status line, and its Read-only pill. */
@Immutable
internal data class BoardPickerContent(
    val initials: String,
    val name: String,
    val readOnly: Boolean,
    val status: BoardsText
) {
    companion object {
        fun of(board: Board): BoardPickerContent {
            val ready = board.counts[BoardColumn.READY] ?: 0
            val readyText = if (ready == 0) {
                BoardsText(DesignR.string.boards_ready_empty)
            } else {
                BoardsText.plural(DesignR.plurals.boards_ready_count, ready)
            }
            val idle = BoardsText.plural(DesignR.plurals.boards_idle_agents, board.idleAgents)
            return BoardPickerContent(
                initials = BoardSections.initials(board.name),
                name = board.name,
                readOnly = board.readOnly,
                status = BoardsText(DesignR.string.boards_status, listOf(idle, readyText))
            )
        }
    }
}

/** One group of the picker's menu under its heading. */
@Immutable
internal data class BoardMenuGroup(val heading: BoardsText, val rows: List<BoardMenuRow>) {
    companion object {
        fun of(section: BoardSection, chosenId: Int?): BoardMenuGroup = BoardMenuGroup(
            heading = when (val group = section.group) {
                is BoardGroup.Workspace -> BoardsText.verbatim(group.name)
                BoardGroup.Personal -> BoardsText(DesignR.string.boards_group_personal)
                BoardGroup.Shared -> BoardsText(DesignR.string.boards_group_shared)
            },
            rows = section.boards.map { board -> BoardMenuRow(board.id, board.name, board.id == chosenId) }
        )
    }
}

/** A board in the menu, ticked when it is the one showing. */
@Immutable
internal data class BoardMenuRow(val boardId: Int, val name: String, val chosen: Boolean)
