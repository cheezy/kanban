package com.stridelikeaboss.feature.boards

import com.stridelikeaboss.core.data.Board
import com.stridelikeaboss.core.data.BoardCard
import com.stridelikeaboss.core.data.BoardColumn
import com.stridelikeaboss.core.data.BoardGoal
import com.stridelikeaboss.core.data.BoardGroup
import com.stridelikeaboss.core.data.BoardLabel
import com.stridelikeaboss.core.data.BoardLoad
import com.stridelikeaboss.core.data.BoardSource
import com.stridelikeaboss.core.data.CachedBoards
import com.stridelikeaboss.core.data.CachedColumn
import com.stridelikeaboss.core.data.ColumnLoad
import com.stridelikeaboss.core.data.ColumnPage
import com.stridelikeaboss.core.data.LabelColor
import com.stridelikeaboss.core.data.PromoteResult
import java.text.Collator
import java.time.Instant
import java.util.Locale
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow

/** The boards and cards the Boards tests show, as the Board artboard draws them. */
internal object Boards {
    val NOW: Instant = Instant.parse("2026-11-21T10:05:00Z")
    private val platform = BoardGroup.Workspace(3, "Platform")

    val web = Board(
        id = 12,
        name = "Web app",
        readOnly = false,
        group = platform,
        counts = counts(backlog = 14, ready = 3, doing = 2, review = 1, done = 128),
        idleAgents = 2
    )

    val api = Board(13, "API", false, platform, counts(backlog = 4, ready = 0), idleAgents = 0)
    val personal = Board(20, "Side projects", false, BoardGroup.Personal, counts(backlog = 1), idleAgents = 1)

    /** A board shared from another Organization, which the person may only read. */
    val shared = Board(31, "Partner roadmap", true, BoardGroup.Shared, counts(backlog = 2, ready = 1), idleAgents = 0)

    val all = listOf(shared, personal, api, web)

    fun counts(
        backlog: Int = 0,
        ready: Int = 0,
        doing: Int = 0,
        review: Int = 0,
        done: Int = 0
    ): Map<BoardColumn, Int> = mapOf(
        BoardColumn.BACKLOG to backlog,
        BoardColumn.READY to ready,
        BoardColumn.DOING to doing,
        BoardColumn.REVIEW to review,
        BoardColumn.DONE to done
    )

    val export = BoardCard(
        id = 2701,
        identifier = "W2701",
        title = "Add the member table",
        priority = "high",
        parentId = 900,
        label = BoardLabel("Frontend", LabelColor.BLUE),
        criteriaCount = 3,
        keyFilesCount = 2,
        securityCount = 1
    )

    /** A card captured from the phone: a title and nothing else yet. */
    val captured =
        BoardCard(2719, "W2719", "Ask legal about the export retention period", "medium", null, null, 0, 0, 0)

    val goal = BoardGoal(900, "G88", "Organizations", done = 4, total = 9)

    /** The board's Goals tweak goal (W3039). */
    val seats = BoardGoal(901, "G512", "Seat management for organizations", done = 1, total = 4)

    /** A goal whose long title wraps at the largest font scale. */
    val longGoal = BoardGoal(902, "G530", "Mitgliederverwaltungsoberflächenüberarbeitung für Organisationen", 2, 7)

    /** [count] plain cards numbered from [from], under the goal [parentId] names. */
    fun cards(count: Int, from: Int = 1, parentId: Int? = null): List<BoardCard> = (from until from + count).map { id ->
        BoardCard(id, "W$id", "Card $id", "low", parentId, null, 1, 1, 0)
    }

    /** The Goals tweak's column: a loose card, two of G512's, one of G530's, then a loose one. */
    fun goalsPage(): ColumnPage = page(
        cards = cards(1, from = 2701) + cards(2, from = 2715, parentId = seats.id) +
            cards(1, from = 2720, parentId = longGoal.id) + listOf(captured),
        goals = listOf(seats, longGoal)
    )

    fun page(
        cards: List<BoardCard> = listOf(export, captured),
        board: Board = web,
        column: BoardColumn = BoardColumn.BACKLOG,
        page: Int = 1,
        total: Int = cards.size,
        nextPage: Int? = null,
        goals: List<BoardGoal> = listOf(goal)
    ): ColumnPage = ColumnPage(board.id, column, cards, goals, page, total, nextPage)

    /** The screen showing [page] of its board, from the boards in [boards]. */
    fun state(
        page: ColumnPage? = page(),
        boards: List<Board> = all,
        boardId: Int? = page?.boardId ?: web.id,
        column: BoardColumn = page?.column ?: BoardColumn.BACKLOG,
        online: Boolean = true,
        boardGone: Boolean = false,
        picked: Set<Int> = emptySet(),
        pickedGoals: Set<Int> = emptySet(),
        needsReview: Boolean = false,
        notice: PromoteNotice? = null
    ): BoardsUiState = BoardsUiState(
        sections = BoardSections.of(boards, Collator.getInstance(Locale.ENGLISH)),
        boardsFetchedAt = NOW,
        boardId = boardId,
        column = column,
        page = page,
        pageFetchedAt = page?.let { NOW },
        online = online,
        boardGone = boardGone,
        picked = picked,
        pickedGoals = pickedGoals,
        needsReview = needsReview,
        notice = notice
    )
}

/** A [BoardSource] whose loads wait until a test answers them, with a network the test switches. */
internal class FakeBoardSource(online: Boolean = true) : BoardSource {
    val network = MutableStateFlow(online)
    var savedBoards: CachedBoards? = null
    val savedColumns = mutableMapOf<Pair<Int, BoardColumn>, CachedColumn>()
    val lists = mutableListOf<ListLoad>()
    val columns = mutableListOf<ColumnRead>()

    override suspend fun boards(show: (List<Board>, Instant) -> Boolean): BoardLoad {
        val load = ListLoad(show)
        lists += load
        return load.result.await()
    }

    override suspend fun column(
        boardId: Int,
        column: BoardColumn,
        page: Int,
        show: (ColumnPage, Instant) -> Boolean
    ): ColumnLoad {
        val read = ColumnRead(boardId, column, page, show)
        columns += read
        return read.result.await()
    }

    override suspend fun cachedBoards(): CachedBoards? = savedBoards

    override suspend fun cachedColumn(boardId: Int, column: BoardColumn): CachedColumn? =
        savedColumns[boardId to column]

    override fun online(): Flow<Boolean> = network

    val promotes = mutableListOf<PromoteCall>()

    override suspend fun promote(
        boardId: Int,
        taskIds: List<Int>,
        goalIds: List<Int>,
        needsReview: Boolean
    ): PromoteResult {
        val call = PromoteCall(boardId, taskIds, goalIds, needsReview)
        promotes += call
        return call.result.await()
    }

    /** One promote waiting for its answer. */
    class PromoteCall(val boardId: Int, val taskIds: List<Int>, val goalIds: List<Int>, val needsReview: Boolean) {
        val result = CompletableDeferred<PromoteResult>()
    }

    /** One boards list waiting for its answer. */
    class ListLoad(val show: (List<Board>, Instant) -> Boolean) {
        val result = CompletableDeferred<BoardLoad>()
        var shown: Boolean? = null

        fun answer(boards: List<Board>, at: Instant = Boards.NOW) {
            shown = show(boards, at)
            result.complete(BoardLoad.Loaded)
        }

        fun fail() {
            result.complete(BoardLoad.Failed)
        }
    }

    /** One column page waiting for its answer. */
    class ColumnRead(
        val boardId: Int,
        val column: BoardColumn,
        val page: Int,
        val show: (ColumnPage, Instant) -> Boolean
    ) {
        val result = CompletableDeferred<ColumnLoad>()
        var shown: Boolean? = null

        fun answer(page: ColumnPage, at: Instant = Boards.NOW) {
            shown = show(page, at)
            result.complete(ColumnLoad.Loaded)
        }

        fun gone() {
            result.complete(ColumnLoad.Gone)
        }

        fun fail() {
            result.complete(ColumnLoad.Failed)
        }
    }
}
