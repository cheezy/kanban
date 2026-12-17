package com.stridelikeaboss.core.data

import java.time.Instant
import kotlinx.coroutines.flow.Flow

/** The person's boards and their columns, from the server and the cache; tests pass a fake. */
public interface BoardSource {
    /** Fetches the boards and hands them to [show], which says whether the screen showed them; only a shown list is cached. */
    public suspend fun boards(show: (List<Board>, Instant) -> Boolean): BoardLoad

    /** Fetches [page] of [column] on board [boardId] and hands it to [show]; only a shown first page is cached. */
    public suspend fun column(
        boardId: Int,
        column: BoardColumn,
        page: Int,
        show: (ColumnPage, Instant) -> Boolean
    ): ColumnLoad

    /** What the cache kept of the boards list, or null when it holds nothing it can read. */
    public suspend fun cachedBoards(): CachedBoards?

    /** What the cache kept of the column's first page, or null. */
    public suspend fun cachedColumn(boardId: Int, column: BoardColumn): CachedColumn?

    /**
     * Moves [taskIds] and the Backlog tasks of [goalIds] on board [boardId] to Ready, setting
     * needs_review when [needsReview]; the server expands each goal, its unloaded tasks included.
     */
    public suspend fun promote(
        boardId: Int,
        taskIds: List<Int>,
        goalIds: List<Int>,
        needsReview: Boolean
    ): PromoteResult

    /** Whether the device has a network now, then its changes. */
    public fun online(): Flow<Boolean>
}

/** How a [BoardSource.boards] ended. */
public sealed interface BoardLoad {
    /** The server answered, and the answer went to `show`. */
    public data object Loaded : BoardLoad

    /** No answer the screen can use came. */
    public data object Failed : BoardLoad
}

/** How a [BoardSource.column] ended. */
public sealed interface ColumnLoad {
    /** The server answered, and the answer went to `show`. */
    public data object Loaded : ColumnLoad

    /** The board is no longer the person's (a 404, and the boards list no longer has it); the cache forgot it. */
    public data object Gone : ColumnLoad

    /** No answer the screen can use came. */
    public data object Failed : ColumnLoad
}
