package com.stridelikeaboss.feature.boards

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import com.stridelikeaboss.core.data.BoardColumn
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.OfflineBanner
import com.stridelikeaboss.core.designsystem.component.OfflineNotice
import com.stridelikeaboss.core.designsystem.component.StatusTone
import com.stridelikeaboss.core.designsystem.component.StrideNotice
import com.stridelikeaboss.core.designsystem.component.currentLocale
import com.stridelikeaboss.core.designsystem.component.wrapping
import java.util.TimeZone

/** The Boards tab over [viewModel]; a tapped card's task goes to [onOpenTask]. */
@Composable
public fun BoardsRoute(viewModel: BoardsViewModel, onOpenTask: (TaskTarget) -> Unit, modifier: Modifier = Modifier) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val opens by rememberUpdatedState(onOpenTask)
    LaunchedEffect(viewModel, lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            viewModel.requests.collect { request ->
                when (request) {
                    is BoardsEffect.Open -> opens(request.target)
                }
            }
        }
    }
    BoardsScreen(
        state = state,
        actions = BoardsActions(
            choose = viewModel::choose,
            select = viewModel::select,
            openMenu = viewModel::openMenu,
            closeMenu = viewModel::closeMenu,
            closeGone = viewModel::closeGone,
            toggle = viewModel::toggle,
            toggleGoal = viewModel::toggleGoal,
            open = viewModel::open,
            showMore = viewModel::showMore,
            setReview = viewModel::setReview,
            clear = viewModel::clear,
            move = viewModel::move,
            closeNotice = viewModel::closeNotice
        ),
        modifier = modifier
    )
}

/** What the Boards screen sends back, each to the view model's function of the same name. */
internal data class BoardsActions(
    val choose: (Int) -> Unit = {},
    val select: (BoardColumn) -> Unit = {},
    val openMenu: () -> Unit = {},
    val closeMenu: () -> Unit = {},
    val closeGone: () -> Unit = {},
    val toggle: (Int) -> Unit = {},
    val toggleGoal: (Int) -> Unit = {},
    val open: (Int) -> Unit = {},
    val showMore: () -> Unit = {},
    val setReview: (Boolean) -> Unit = {},
    val clear: () -> Unit = {},
    val move: () -> Unit = {},
    val closeNotice: () -> Unit = {}
)

/**
 * The Board artboard: the picker, the column chips and the chosen column's
 * cards with Show more, or what stands in for them, and in a Backlog the
 * person may change, the promote bar pinned under the list once a card is picked.
 */
@Composable
internal fun BoardsScreen(
    state: BoardsUiState,
    actions: BoardsActions,
    modifier: Modifier = Modifier,
    timeZone: TimeZone = TimeZone.getDefault()
) {
    val navigationInset = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    // The bar takes the navigation bar's inset itself when it shows.
    val bottomInset = if (state.showsPromoteBar) 0.dp else navigationInset
    Column(modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally) {
        LazyColumn(
            modifier = Modifier.widthIn(max = MAX_WIDTH).fillMaxWidth().weight(1f).testTag(BoardsTags.LIST),
            contentPadding = listPadding(bottomInset),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            for (item in state.items) {
                boardsItem(item, state, actions, timeZone)
            }
        }
        if (state.showsPromoteBar) PromoteBar(state, actions)
    }
}

private fun LazyListScope.boardsItem(
    item: BoardsItem,
    state: BoardsUiState,
    actions: BoardsActions,
    timeZone: TimeZone
) {
    if (item == BoardsItem.CARDS) {
        items(state.rows, key = { row -> row.key }) { row ->
            ColumnRow(row, actions)
        }
    } else {
        item(key = item.name) { BoardsPart(item, state, actions, timeZone) }
    }
}

@Composable
private fun BoardsPart(item: BoardsItem, state: BoardsUiState, actions: BoardsActions, timeZone: TimeZone) {
    when (item) {
        BoardsItem.OFFLINE -> state.offlineSince?.let { fetchedAt ->
            OfflineBanner(fetchedAt = fetchedAt, timeZone = timeZone)
        }

        BoardsItem.GONE -> StrideNotice(
            text = stringResource(DesignR.string.boards_board_gone),
            icon = R.drawable.ic_task_gone,
            tone = StatusTone.Blocked,
            modifier = Modifier.testTag(BoardsTags.GONE),
            onClose = actions.closeGone
        )

        BoardsItem.LOADING -> Skeleton(DesignR.string.boards_loading, BOARD_SKELETON)

        BoardsItem.NOTHING_SAVED, BoardsItem.COLUMN_NOTHING_SAVED -> OfflineNotice(
            stringResource(DesignR.string.now_offline_nothing),
            Modifier.testTag(BoardsTags.NOTHING_SAVED)
        )

        BoardsItem.EMPTY -> Words(stringResource(DesignR.string.boards_empty), BoardsTags.EMPTY)

        BoardsItem.PICKER -> state.picker?.let { picker ->
            BoardPicker(picker, state.menu, state.menuOpen, actions.openMenu, actions.closeMenu, actions.choose)
        }

        BoardsItem.CHIPS -> ColumnChips(state.chips, actions.select)

        BoardsItem.DONE_LINE -> Words(stringResource(DesignR.string.boards_done_read_only), BoardsTags.DONE_LINE)

        BoardsItem.NOTICE -> state.notice?.let { notice ->
            StrideNotice(
                text = boardsString(notice.text),
                icon = notice.icon,
                tone = notice.tone,
                modifier = Modifier.testTag(BoardsTags.NOTICE),
                onClose = actions.closeNotice
            )
        }

        BoardsItem.HEADING -> PromoteHeading()

        BoardsItem.COLUMN_LOADING -> Skeleton(DesignR.string.boards_column_loading, COLUMN_SKELETON)

        BoardsItem.COLUMN_EMPTY -> Words(boardsString(state.emptyText), BoardsTags.COLUMN_EMPTY)

        BoardsItem.SHOW_MORE -> TextButton(
            onClick = actions.showMore,
            enabled = state.canShowMore,
            modifier = Modifier.fillMaxWidth().testTag(BoardsTags.SHOW_MORE)
        ) {
            Text(
                stringResource(DesignR.string.boards_show_more),
                style = MaterialTheme.typography.labelLarge.wrapping()
            )
        }

        BoardsItem.CARDS -> Unit
    }
}

/** A row of the column: a goal's card, or a task's card set in by the row's indent. */
@Composable
private fun ColumnRow(row: BoardColumnRow, actions: BoardsActions) {
    when (row) {
        is BoardColumnRow.Goal -> BoardGoalRow(row.goal, onToggle = { actions.toggleGoal(row.goal.id) })

        is BoardColumnRow.Task -> BoardCardItem(
            row.card,
            onOpen = { actions.open(row.card.id) },
            onToggle = { actions.toggle(row.card.id) },
            modifier = Modifier.padding(start = row.indent)
        )
    }
}

/** The design's `.meta` line in `ink-3`. */
@Composable
private fun Words(text: String, tag: String) {
    Text(
        text,
        color = StrideTheme.colors.ink3,
        style = StrideTextStyles.footnote.wrapping(),
        modifier = Modifier.testTag(tag)
    )
}

/** The `.ucase` line over the cards a person may pick, a heading for TalkBack. */
@Composable
private fun PromoteHeading() {
    Text(
        text = stringResource(DesignR.string.boards_promote_heading).uppercase(currentLocale()),
        color = StrideTheme.colors.ink3,
        style = StrideTextStyles.label.wrapping(),
        modifier = Modifier
            .padding(start = 2.dp, top = 2.dp, end = 2.dp)
            .semantics { heading() }
            .testTag(BoardsTags.HEADING)
    )
}

/** Grey boxes in the shape of what loads, read by TalkBack as [label]. */
@Composable
private fun Skeleton(label: Int, heights: List<Dp>) {
    val words = stringResource(label)
    Column(
        modifier = Modifier.fillMaxWidth().clearAndSetSemantics {
            contentDescription = words
            testTag = BoardsTags.LOADING
        },
        verticalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        for (height in heights) {
            Box(
                Modifier
                    .fillMaxWidth()
                    .height(height)
                    .background(StrideTheme.colors.surfaceSunken, MaterialTheme.shapes.medium)
            )
        }
    }
}

/** The `.scroll`'s padding, with the navigation bar's inset under it. */
private fun listPadding(bottomInset: Dp): PaddingValues =
    PaddingValues(start = 16.dp, top = 8.dp, end = 16.dp, bottom = 16.dp + bottomInset)

private val BOARD_SKELETON = listOf(48.dp, 32.dp, 96.dp, 96.dp)
private val COLUMN_SKELETON = listOf(96.dp, 96.dp, 96.dp)

/** The tags the Boards screen's tests find its parts by. */
internal object BoardsTags {
    const val LIST = "boards-list"
    const val LOADING = "boards-loading"
    const val NOTHING_SAVED = "boards-nothing-saved"
    const val EMPTY = "boards-empty"
    const val GONE = "boards-gone"
    const val PICKER = "boards-picker"
    const val READ_ONLY = "boards-read-only"
    const val MENU = "boards-menu"
    const val MENU_ROW = "boards-menu-row"
    const val CHIPS = "boards-chips"
    const val CHIP = "boards-chip"
    const val DONE_LINE = "boards-done-line"
    const val COLUMN_EMPTY = "boards-column-empty"
    const val CARD = "boards-card"
    const val GOAL_CARD = "boards-goal-card"
    const val CHECK = "boards-check"
    const val GOAL_CHECK = "boards-goal-check"
    const val SHOW_MORE = "boards-show-more"
    const val NOTICE = "boards-notice"
    const val HEADING = "boards-promote-heading"
    const val PROMOTE_BAR = "boards-promote-bar"
    const val PROMOTE_REVIEW = "boards-promote-review"
    const val PROMOTE_OFFLINE = "boards-promote-offline"
    const val PROMOTE_CLEAR = "boards-promote-clear"
    const val PROMOTE_MOVE = "boards-promote-move"
}
