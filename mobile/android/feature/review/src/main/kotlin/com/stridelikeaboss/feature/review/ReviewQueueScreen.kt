package com.stridelikeaboss.feature.review

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.VerticalDivider
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.OfflineBanner
import com.stridelikeaboss.core.designsystem.component.OfflineNotice
import com.stridelikeaboss.core.designsystem.component.ReviewQueueCard
import com.stridelikeaboss.core.designsystem.component.ReviewQueueRow
import com.stridelikeaboss.core.designsystem.component.textScaled
import com.stridelikeaboss.core.designsystem.component.wrapping
import java.util.TimeZone

/** The Review queue over [viewModel]; [wide] when the window shows the navigation rail. */
@Composable
public fun ReviewQueueRoute(viewModel: ReviewQueueViewModel, wide: Boolean, modifier: Modifier = Modifier) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    ReviewQueueScreen(state = state, wide = wide, onRefresh = viewModel::refresh, modifier = modifier)
}

/**
 * The AndroidReviewQueue board on a phone, or the queue column of the
 * AndroidTabletReview board beside the workspace when [wide].
 */
@Composable
internal fun ReviewQueueScreen(
    state: ReviewQueueUiState,
    wide: Boolean,
    onRefresh: () -> Unit,
    modifier: Modifier = Modifier,
    timeZone: TimeZone = TimeZone.getDefault()
) {
    if (wide) {
        Row(modifier.fillMaxSize()) {
            Column(Modifier.width(QUEUE_COLUMN).fillMaxHeight().background(MaterialTheme.colorScheme.background)) {
                PaneHeader(state)
                QueueList(state, onRefresh, timeZone, Modifier.fillMaxWidth(), compactRows = true)
            }
            VerticalDivider(color = MaterialTheme.colorScheme.outlineVariant)
            Workspace(state, Modifier.weight(1f))
        }
    } else {
        Column(modifier = modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally) {
            if (state.showsWaiting) {
                WaitingLine(
                    state.waiting,
                    MaterialTheme.typography.bodyMedium,
                    StrideTheme.colors.ink2,
                    Modifier.widthIn(max = MAX_WIDTH).fillMaxWidth().padding(start = 16.dp, end = 16.dp, bottom = 12.dp)
                )
            }
            QueueList(state, onRefresh, timeZone, Modifier.widthIn(max = MAX_WIDTH).fillMaxWidth())
        }
    }
}

/**
 * The tablet column's "Review" title and its waiting count, on one line; the
 * count moves under the title when the title would get less than its longest word.
 */
@Composable
private fun PaneHeader(state: ReviewQueueUiState) {
    FlowRow(
        modifier = Modifier.fillMaxWidth().padding(start = 16.dp, top = 26.dp, end = 16.dp, bottom = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        itemVerticalAlignment = Alignment.CenterVertically
    ) {
        Text(
            text = stringResource(DesignR.string.tab_review),
            style = StrideTextStyles.paneTitle.wrapping(),
            color = MaterialTheme.colorScheme.onSurface,
            modifier = Modifier.weight(1f).semantics { heading() }
        )
        if (state.showsWaiting) WaitingLine(state.waiting, MaterialTheme.typography.bodySmall, StrideTheme.colors.ink3)
    }
}

/** "N waiting on you", in ink-2 under the phone's top bar and ink-3 beside the tablet's title. */
@Composable
private fun WaitingLine(count: Int, style: TextStyle, color: Color, modifier: Modifier = Modifier) {
    Text(
        text = pluralStringResource(DesignR.plurals.goal_waiting_on_you, count, count),
        style = style.wrapping(),
        color = color,
        modifier = modifier.testTag(ReviewQueueTags.WAITING)
    )
}

/**
 * The queue under the offline banner; pulling it down fetches the queue again.
 * The tablet's column draws [compactRows], the board's edge-to-edge `.rq` rows.
 */
@Composable
private fun QueueList(
    state: ReviewQueueUiState,
    onRefresh: () -> Unit,
    timeZone: TimeZone,
    modifier: Modifier,
    compactRows: Boolean = false
) {
    val inset = if (compactRows) Modifier.padding(horizontal = 16.dp) else Modifier
    PullToRefreshBox(isRefreshing = state.refreshing, onRefresh = onRefresh, modifier = modifier) {
        LazyColumn(
            modifier = Modifier.fillMaxSize().testTag(ReviewQueueTags.LIST),
            contentPadding = if (compactRows) COLUMN_PADDING else LIST_PADDING,
            verticalArrangement = Arrangement.spacedBy(if (compactRows) 0.dp else 12.dp)
        ) {
            state.offlineSince?.let { fetchedAt ->
                item(key = "offline") { OfflineBanner(fetchedAt = fetchedAt, timeZone = timeZone, modifier = inset) }
            }
            when (state.content) {
                ReviewQueueContent.LOADING -> item(key = "loading") { LoadingSkeleton(inset) }

                ReviewQueueContent.NOTHING_SAVED -> item(key = "nothing") {
                    OfflineNotice(
                        stringResource(DesignR.string.now_offline_nothing),
                        inset.testTag(ReviewQueueTags.NOTHING_SAVED)
                    )
                }

                ReviewQueueContent.EMPTY -> item(key = "empty") { EmptyState() }

                ReviewQueueContent.ROWS -> items(state.rows, key = { row -> row.id }) { row ->
                    if (compactRows) ReviewQueueRow(row.content) else ReviewQueueCard(row.content)
                }
            }
        }
    }
}

/** Three sunken cards in the shape of the queue's rows, read as one label. */
@Composable
private fun LoadingSkeleton(modifier: Modifier) {
    val label = stringResource(DesignR.string.review_queue_loading)
    Column(
        modifier = modifier.clearAndSetSemantics {
            contentDescription = label
            testTag = ReviewQueueTags.LOADING
        },
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        repeat(SKELETON_CARDS) {
            Box(
                Modifier
                    .fillMaxWidth()
                    .height(SKELETON_HEIGHT)
                    .background(StrideTheme.colors.surfaceSunken, MaterialTheme.shapes.large)
            )
        }
    }
}

/** No review waits on the person: the board's check and sentence, read as one. */
@Composable
private fun EmptyState() {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .semantics(mergeDescendants = true) {}
            .testTag(ReviewQueueTags.EMPTY)
            .padding(horizontal = 24.dp, vertical = 64.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        Icon(
            painter = painterResource(R.drawable.ic_review_done),
            contentDescription = null,
            tint = StrideTheme.colors.stDone,
            modifier = Modifier.size(textScaled(EMPTY_ICON))
        )
        Text(
            text = stringResource(DesignR.string.review_queue_empty),
            color = StrideTheme.colors.ink2,
            style = MaterialTheme.typography.bodyLarge.wrapping(),
            textAlign = TextAlign.Center
        )
    }
}

/** The tablet's workspace, which a later task fills with the review; until then it says what to do. */
@Composable
private fun Workspace(state: ReviewQueueUiState, modifier: Modifier) {
    Box(modifier.fillMaxHeight().padding(24.dp).testTag(ReviewQueueTags.WORKSPACE), Alignment.Center) {
        Text(
            text = stringResource(state.workspaceText),
            color = StrideTheme.colors.ink2,
            style = MaterialTheme.typography.bodyLarge.wrapping(),
            textAlign = TextAlign.Center
        )
    }
}

/** The tags the screen's tests find its parts by. */
internal object ReviewQueueTags {
    const val LIST = "review-queue-list"
    const val WAITING = "review-queue-waiting"
    const val LOADING = "review-queue-loading"
    const val NOTHING_SAVED = "review-queue-nothing-saved"
    const val EMPTY = "review-queue-empty"
    const val WORKSPACE = "review-queue-workspace"
}

private val MAX_WIDTH = 640.dp
private val QUEUE_COLUMN = 300.dp
private val LIST_PADDING = PaddingValues(start = 16.dp, end = 16.dp, bottom = 16.dp)
private val COLUMN_PADDING = PaddingValues(bottom = 16.dp)
private val SKELETON_HEIGHT = 140.dp
private const val SKELETON_CARDS = 3
private const val EMPTY_ICON = 24f
