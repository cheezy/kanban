package com.stridelikeaboss.feature.boards

import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.data.Board
import com.stridelikeaboss.core.data.BoardColumn
import com.stridelikeaboss.core.data.BoardGroup
import com.stridelikeaboss.core.designsystem.R as DesignR
import java.text.Collator

/** One group of the board picker's menu: a workspace, Personal or Shared, with its boards in order. */
@Immutable
internal data class BoardSection(val group: BoardGroup, val boards: List<Board>)

/** How the picker files and orders the person's boards, as section 5.1 of the design and the iOS app do. */
internal object BoardSections {
    /**
     * Workspaces by name in the reader's language, then Personal, then Shared;
     * boards by name within each, ties by id, and no group left empty.
     */
    fun of(boards: List<Board>, collator: Collator = Collator.getInstance()): List<BoardSection> {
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
            grouped[group]?.let { members -> BoardSection(group, members.sortedWith(byName)) }
        }
    }

    /** The picker badge's letters: the first of the name's first two words, else its first two, in capitals. */
    fun initials(name: String): String {
        val words = name.trim().split(WHITESPACE).filter { word -> word.isNotEmpty() }
        val letters = when {
            words.size >= 2 -> firstLetter(words[0]) + firstLetter(words[1])
            words.size == 1 -> firstLetters(words[0], 2)
            else -> ""
        }
        return letters.uppercase()
    }

    private fun firstLetter(word: String): String = firstLetters(word, 1)

    private fun firstLetters(word: String, count: Int): String {
        val end = word.offsetByCodePoints(0, minOf(count, word.codePointCount(0, word.length)))
        return word.substring(0, end)
    }

    private val WHITESPACE = Regex("\\s+")
}

/** The string a column's chip, empty line and menu read it by. */
internal val BoardColumn.label: Int
    get() = when (this) {
        BoardColumn.BACKLOG -> DesignR.string.boards_column_backlog
        BoardColumn.READY -> DesignR.string.boards_column_ready
        BoardColumn.DOING -> DesignR.string.boards_column_doing
        BoardColumn.REVIEW -> DesignR.string.boards_column_review
        BoardColumn.DONE -> DesignR.string.boards_column_done
    }
