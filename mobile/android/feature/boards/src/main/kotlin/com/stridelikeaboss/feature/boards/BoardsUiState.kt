package com.stridelikeaboss.feature.boards

import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.data.Board
import com.stridelikeaboss.core.data.BoardColumn
import com.stridelikeaboss.core.data.ColumnPage
import com.stridelikeaboss.core.designsystem.R as DesignR
import java.time.Instant

/**
 * What the Boards screen shows: the person's boards in the picker's groups,
 * the chosen board and column, and the column's cards so far, each from the
 * server or, marked offline, from what the cache kept.
 */
@Immutable
internal data class BoardsUiState(
    val sections: List<BoardSection>? = null,
    val boardsFetchedAt: Instant? = null,
    val boardId: Int? = null,
    val column: BoardColumn = BoardColumn.BACKLOG,
    val page: ColumnPage? = null,
    val pageFetchedAt: Instant? = null,
    /** The chosen column's total from its newest page, when that is newer than the list's count. */
    val chosenTotal: Int? = null,
    val online: Boolean = true,
    val listFailed: Boolean = false,
    val columnFailed: Boolean = false,
    val loadingMore: Boolean = false,
    /** A board the person lost while it showed; the notice stays until another board is chosen or it is closed. */
    val boardGone: Boolean = false,
    val menuOpen: Boolean = false,
    val picked: Set<Int> = emptySet(),
    /** The picked goals, which the promote sends in goal_ids for the server to expand (W3040). */
    val pickedGoals: Set<Int> = emptySet(),
    /** The goal of each picked task that has one, so picking that goal takes the task in. */
    val pickedGoalOf: Map<Int, Int> = emptyMap(),
    /** Review them before Done: the moved tasks get needs_review. */
    val needsReview: Boolean = false,
    val promoting: Boolean = false,
    val notice: PromoteNotice? = null
) {
    val board: Board? get() = sections?.firstNotNullOfOrNull { section -> section.boards.find { it.id == boardId } }

    val isOffline: Boolean get() = !online || listFailed || columnFailed

    /** The oldest fetch time of what shows, which the offline banner names, or null while it is current. */
    val offlineSince: Instant? get() = listOfNotNull(boardsFetchedAt, pageFetchedAt).minOrNull()?.takeIf { isOffline }

    val content: BoardsContent
        get() = when {
            sections == null && isOffline -> BoardsContent.NOTHING_SAVED
            sections == null -> BoardsContent.LOADING
            board == null -> BoardsContent.EMPTY
            else -> BoardsContent.BOARD
        }

    val columnContent: ColumnContent
        get() = when {
            page == null && isOffline -> ColumnContent.NOTHING_SAVED
            page == null -> ColumnContent.LOADING
            page.cards.isEmpty() -> ColumnContent.EMPTY
            else -> ColumnContent.CARDS
        }

    val picker: BoardPickerContent? get() = board?.let(BoardPickerContent::of)

    val menu: List<BoardMenuGroup> get() = sections.orEmpty().map { section -> BoardMenuGroup.of(section, boardId) }

    val chips: List<ColumnChipContent>
        get() = BoardColumn.entries.map { entry ->
            val chosen = entry == column
            val listed = board?.counts?.get(entry) ?: 0
            val count = when {
                entry.isReadOnly -> null
                chosen -> chosenTotal ?: listed
                else -> listed
            }
            ColumnChipContent(entry, entry.label, count, chosen)
        }

    val showsDoneLine: Boolean get() = column.isReadOnly

    /** Backlog cards carry a check while the board is one the person may change. */
    val showsChecks: Boolean get() = column == BoardColumn.BACKLOG && board?.readOnly == false

    /** The picks a promote sends: a goal counts once, however many tasks it moves (W3040). */
    val pickCount: Int get() = picked.size + pickedGoals.size

    val cards: List<BoardCardContent>
        get() = page?.cards.orEmpty().map { card ->
            val withGoal = card.parentId?.let { goalId -> goalId in pickedGoals } == true
            BoardCardContent.of(card, showsChecks, card.id in picked, withGoal, canPick(card.id))
        }

    /** The column's list: a goal's card at its first task's place and its tasks set in after it (W3039). */
    val rows: List<BoardColumnRow>
        get() = BoardColumnSections.rows(
            cards,
            page?.goals.orEmpty().map { goal -> BoardGoalContent.of(goal, goalCheck(goal.id)) }
        )

    /** The picked tasks a pick of goal [goalId] takes in, which then no longer count apart. */
    fun pickedUnder(goalId: Int): Set<Int> = picked.filterTo(mutableSetOf()) { id -> pickedGoalOf[id] == goalId }

    /** A task's check changes while no promote is on its way, and a new pick stops at the limit. */
    fun canPick(cardId: Int): Boolean = !promoting && (cardId in picked || pickCount < BoardsViewModel.PICK_LIMIT)

    /** A goal's check, as a task's, with the picked tasks it takes in counted out. */
    fun canPickGoal(goalId: Int): Boolean = !promoting &&
        (goalId in pickedGoals || pickCount - pickedUnder(goalId).size < BoardsViewModel.PICK_LIMIT)

    private fun goalCheck(goalId: Int): BoardGoalCheck? =
        BoardGoalCheck(goalId in pickedGoals, canPickGoal(goalId)).takeIf { showsChecks }

    val emptyText: BoardsText get() = BoardsText(DesignR.string.boards_column_empty, listOf(BoardsText(column.label)))

    val showsMore: Boolean get() = columnContent == ColumnContent.CARDS && page?.nextPage != null

    val canShowMore: Boolean get() = showsMore && !loadingMore

    /** The promote bar shows while the person may pick and has picked a card. */
    val showsPromoteBar: Boolean get() = showsChecks && pickCount > 0

    /** Move needs a connection and waits for the promote on its way. */
    val canMove: Boolean get() = showsPromoteBar && !isOffline && !promoting

    /** Clear and the switch hold still while a promote is on its way. */
    val canChangePicks: Boolean get() = !promoting

    val showsOfflineNote: Boolean get() = showsPromoteBar && isOffline

    val moveText: BoardsText get() = BoardsText.plural(DesignR.plurals.boards_promote_move, pickCount)

    /** The screen's parts from the top, so the screen draws what this list names and decides nothing. */
    val items: List<BoardsItem>
        get() = buildList {
            if (offlineSince != null) add(BoardsItem.OFFLINE)
            if (boardGone) add(BoardsItem.GONE)
            when (content) {
                BoardsContent.LOADING -> add(BoardsItem.LOADING)
                BoardsContent.NOTHING_SAVED -> add(BoardsItem.NOTHING_SAVED)
                BoardsContent.EMPTY -> add(BoardsItem.EMPTY)
                BoardsContent.BOARD -> addAll(boardItems)
            }
        }

    private val boardItems: List<BoardsItem>
        get() = buildList {
            add(BoardsItem.PICKER)
            add(BoardsItem.CHIPS)
            if (showsDoneLine) add(BoardsItem.DONE_LINE)
            if (notice != null) add(BoardsItem.NOTICE)
            if (showsChecks && columnContent == ColumnContent.CARDS) add(BoardsItem.HEADING)
            when (columnContent) {
                ColumnContent.LOADING -> add(BoardsItem.COLUMN_LOADING)
                ColumnContent.NOTHING_SAVED -> add(BoardsItem.COLUMN_NOTHING_SAVED)
                ColumnContent.EMPTY -> add(BoardsItem.COLUMN_EMPTY)
                ColumnContent.CARDS -> add(BoardsItem.CARDS)
            }
            if (showsMore) add(BoardsItem.SHOW_MORE)
        }
}

/** A part of the Boards screen, in the order [BoardsUiState.items] lists them. */
internal enum class BoardsItem {
    OFFLINE,
    GONE,
    LOADING,
    NOTHING_SAVED,
    EMPTY,
    PICKER,
    CHIPS,
    DONE_LINE,
    NOTICE,
    HEADING,
    COLUMN_LOADING,
    COLUMN_NOTHING_SAVED,
    COLUMN_EMPTY,
    CARDS,
    SHOW_MORE
}

/** What fills the screen under the top bar. */
internal enum class BoardsContent {
    LOADING,

    /** Offline, with no copy of the boards on the device. */
    NOTHING_SAVED,

    /** The person has no boards. */
    EMPTY,
    BOARD
}

/** What fills the chosen column under the chips. */
internal enum class ColumnContent {
    LOADING,
    NOTHING_SAVED,
    EMPTY,
    CARDS
}
