package com.stridelikeaboss.feature.boards

import com.stridelikeaboss.core.data.BoardColumn

/**
 * The column totals the pages answered, each with the ask that fetched it, so
 * an older answer never replaces a newer count: a list or page asked for
 * before the kept count was fetched is refused, as the iOS app's twin does.
 */
internal class BoardColumnTotals {
    private val kept = mutableMapOf<Pair<Int, BoardColumn>, Kept>()
    private var listAsk = 0

    /** Keeps [count] for [column] of [boardId] unless the list or a kept count was asked for after [ask]. */
    fun record(count: Int, column: BoardColumn, boardId: Int, ask: Int) {
        if (ask <= listAsk) return
        val key = boardId to column
        val current = kept[key]
        if (current != null && current.ask >= ask) return
        kept[key] = Kept(count, ask)
    }

    /** A list asked for at [ask] showed: its counts replace every total asked for before it. */
    fun showList(ask: Int) {
        listAsk = maxOf(listAsk, ask)
        kept.entries.removeAll { entry -> entry.value.ask <= listAsk }
    }

    /** The kept total of [column] on [boardId], or null when the list's count is the newest. */
    fun total(boardId: Int, column: BoardColumn): Int? = kept[boardId to column]?.count

    fun clear() {
        kept.clear()
        listAsk = 0
    }

    private data class Kept(val count: Int, val ask: Int)
}
