package com.stridelikeaboss.feature.now

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.OfflineBanner
import com.stridelikeaboss.core.designsystem.component.OfflineNotice
import com.stridelikeaboss.core.designsystem.component.StrideNotice
import com.stridelikeaboss.core.designsystem.component.currentLocale
import com.stridelikeaboss.core.designsystem.component.textScaled
import com.stridelikeaboss.core.designsystem.component.wrapping
import java.util.TimeZone

/** The Now screen over [viewModel], opening what a card's button names through [navigator]. */
@Composable
public fun NowRoute(viewModel: NowViewModel, navigator: NowNavigator, modifier: Modifier = Modifier) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val opens by rememberUpdatedState(navigator)
    LaunchedEffect(viewModel, lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            viewModel.effects.collect { effect ->
                when (effect) {
                    is NowEffect.Open -> opens.open(effect.destination)
                }
            }
        }
    }
    NowScreen(
        state = state,
        onFilter = viewModel::select,
        onAction = viewModel::act,
        onOpenBoard = viewModel::openBoard,
        onCloseNotice = viewModel::dismissNotice,
        modifier = modifier,
        onFocusShown = viewModel::focusShown
    )
    NowSheetHost(
        state = state,
        onDraft = viewModel::updateDraft,
        onSend = viewModel::sendReply,
        onDismiss = viewModel::dismissSheet
    )
}

/**
 * The AndroidMain board's Now, in one column at most 640 dp wide; [NowUiState.content]
 * decides what shows below the filters.
 */
@Composable
internal fun NowScreen(
    state: NowUiState,
    onFilter: (NowFilter) -> Unit,
    onAction: (NowCard, NowAction) -> Unit,
    onOpenBoard: (NowCard) -> Unit,
    onCloseNotice: () -> Unit,
    modifier: Modifier = Modifier,
    timeZone: TimeZone = TimeZone.getDefault(),
    onFocusShown: () -> Unit = {}
) {
    val list = rememberLazyListState()
    val shown by rememberUpdatedState(onFocusShown)
    LaunchedEffect(state.focusIndex) {
        state.focusIndex?.let { index ->
            list.scrollToItem(index)
            shown()
        }
    }
    Column(modifier = modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally) {
        NowHeader(state, Modifier.widthIn(max = MAX_WIDTH))
        LazyColumn(
            state = list,
            modifier = Modifier.widthIn(max = MAX_WIDTH).fillMaxWidth().testTag(NowTags.LIST),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            items(state.leadingRows, key = { row -> row.name }) { row ->
                when (row) {
                    NowRow.OFFLINE -> state.offlineSince?.let { at ->
                        OfflineBanner(fetchedAt = at, timeZone = timeZone)
                    }

                    NowRow.FILTERS -> NowFilterBar(state, onFilter)

                    NowRow.NOTICE -> state.notice?.let { notice ->
                        StrideNotice(nowString(notice.text), notice.icon, notice.tone, onClose = onCloseNotice)
                    }

                    NowRow.SORTED -> SortedHeading()
                }
            }
            when (state.content) {
                NowContent.LOADING -> item(key = "loading") { LoadingSkeleton() }

                NowContent.NOTHING_SAVED -> item(key = "nothing") { NothingSaved() }

                NowContent.EMPTY -> item(key = "empty") { EmptyState() }

                NowContent.CARDS -> items(state.visibleCards, key = { card -> card.id }) { card ->
                    NowCardView(card, state.isOffline, state.isMoving(card), onAction, onOpenBoard)
                }
            }
        }
    }
}

/** How the cards are sorted, as the heading over them. */
@Composable
private fun SortedHeading() {
    Text(
        text = stringResource(DesignR.string.now_sorted).uppercase(currentLocale()),
        color = StrideTheme.colors.ink3,
        style = StrideTextStyles.label.wrapping(),
        modifier = Modifier.padding(start = 2.dp, top = 2.dp, end = 2.dp).semantics { heading() }
    )
}

/** Three sunken cards in the shape of decision cards, read as one label. */
@Composable
private fun LoadingSkeleton() {
    val label = stringResource(DesignR.string.now_loading)
    Column(
        modifier = Modifier.clearAndSetSemantics {
            contentDescription = label
            testTag = NowTags.LOADING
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

/** Offline before anything was saved: the offline notice with nothing under it. */
@Composable
private fun NothingSaved() {
    OfflineNotice(stringResource(DesignR.string.now_offline_nothing), Modifier.testTag(NowTags.NOTHING_SAVED))
}

/** Nothing waits on the person. */
@Composable
private fun EmptyState() {
    val colors = StrideTheme.colors
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .semantics(mergeDescendants = true) {}
            .testTag(NowTags.EMPTY)
            .padding(vertical = 40.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Icon(
            painter = painterResource(R.drawable.ic_now_done),
            contentDescription = null,
            tint = colors.stDone,
            modifier = Modifier.size(textScaled(EMPTY_ICON))
        )
        Text(
            text = stringResource(DesignR.string.now_empty),
            color = colors.ink2,
            style = MaterialTheme.typography.bodyLarge.wrapping(),
            textAlign = TextAlign.Center
        )
    }
}

/** The tags the tests find the screen's states by. */
internal object NowTags {
    const val LIST = "now-list"
    const val LOADING = "now-loading"
    const val NOTHING_SAVED = "now-nothing-saved"
    const val EMPTY = "now-empty"
}

private val MAX_WIDTH = 640.dp
private val SKELETON_HEIGHT = 140.dp
private const val SKELETON_CARDS = 3
private const val EMPTY_ICON = 34f
