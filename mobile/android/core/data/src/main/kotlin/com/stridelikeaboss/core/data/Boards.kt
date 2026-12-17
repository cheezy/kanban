package com.stridelikeaboss.core.data

import java.time.Instant

/** A board's five columns in the board's order; Done never changes from the phone. */
public enum class BoardColumn(internal val apiName: String) {
    BACKLOG("Backlog"),
    READY("Ready"),
    DOING("Doing"),
    REVIEW("Review"),
    DONE("Done");

    public val isReadOnly: Boolean get() = this == DONE
}

/** Where the picker files a board: a workspace of the person's, their personal one, or shared from elsewhere. */
public sealed interface BoardGroup {
    public data class Workspace(val id: Int, val name: String) : BoardGroup

    public data object Personal : BoardGroup

    public data object Shared : BoardGroup
}

/** A board from `GET /api/me/boards`, with the server's count of each column. */
public data class Board(
    val id: Int,
    val name: String,
    val readOnly: Boolean,
    val group: BoardGroup,
    val counts: Map<BoardColumn, Int>,
    val idleAgents: Int
)

/** One page of a column, 100 cards at most, with the goals that parent them. */
public data class ColumnPage(
    val boardId: Int,
    val column: BoardColumn,
    val cards: List<BoardCard>,
    val goals: List<BoardGoal>,
    val page: Int,
    val total: Int,
    val nextPage: Int?
)

/** A task card; [parentId] names its goal, which the page's goals list describes when it is live. */
public data class BoardCard(
    val id: Int,
    val identifier: String,
    val title: String,
    val priority: String,
    val parentId: Int?,
    val label: BoardLabel?,
    val criteriaCount: Int,
    val keyFilesCount: Int,
    val securityCount: Int
)

/** A card's first label, in one of the nine label colours. */
public data class BoardLabel(val name: String, val color: LabelColor)

/** The label colours the web offers; one the app does not know shows grey. */
public enum class LabelColor { GRAY, RED, ORANGE, YELLOW, GREEN, TEAL, BLUE, PURPLE, PINK }

/** A goal that parents a card on the page, with its live task counts. */
public data class BoardGoal(val id: Int, val identifier: String, val title: String, val done: Int, val total: Int)

/** What the cache kept of the boards list, with when it was fetched. */
public data class CachedBoards(val boards: List<Board>, val fetchedAt: Instant)

/** What the cache kept of a column's first page, with when it was fetched. */
public data class CachedColumn(val page: ColumnPage, val fetchedAt: Instant)
