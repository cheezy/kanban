package com.stridelikeaboss.feature.review

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.PagerState
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.OfflineBanner
import com.stridelikeaboss.core.designsystem.component.OfflineNotice
import java.util.TimeZone

/**
 * File [index] of [taskId]'s review over [viewModel], kept out of screenshots
 * while it shows. Back to verdicts goes through [onBack]. [covered] says a
 * sheet of the shell's is open over it, which turns its shortcut off.
 */
@Composable
public fun DiffRoute(
    viewModel: DiffViewModel,
    taskId: Int,
    index: Int,
    covered: Boolean,
    onBack: () -> Unit,
    modifier: Modifier = Modifier
) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    val activity = LocalContext.current.activity()
    LaunchedEffect(viewModel, taskId, index) { viewModel.open(taskId, index) }
    DisposableEffect(viewModel, activity, taskId) {
        viewModel.enter(taskId)
        onDispose { viewModel.leave(taskId, activity?.isChangingConfigurations == true) }
    }
    SecureWindow()
    DiffScreen(
        state = state,
        actions = DiffActions(
            onNext = viewModel::next,
            onPrevious = viewModel::previous,
            onShowPage = viewModel::showPage,
            onBack = onBack
        ),
        modifier = modifier,
        shortcuts = state.shortcuts(covered)
    )
}

/**
 * What a review's files send back: Next, Previous and the page a swipe settled
 * on, and the file screen's Back to verdicts, which the workspace has none of.
 */
internal class DiffActions(
    val onNext: () -> Unit,
    val onPrevious: () -> Unit,
    val onShowPage: (Int) -> Unit,
    val onBack: () -> Unit = {}
)

/**
 * The AndroidDiff board: the file's header, its notes and its lines, one
 * file to a page, with Back to verdicts, Previous and Next pinned under them.
 * F is Next on a keyboard while [shortcuts] has it on.
 */
@Composable
internal fun DiffScreen(
    state: DiffUiState,
    actions: DiffActions,
    modifier: Modifier = Modifier,
    timeZone: TimeZone = TimeZone.getDefault(),
    shortcuts: ReviewShortcuts = ReviewShortcuts()
) {
    Column(
        modifier.fillMaxSize().reviewShortcuts(shortcuts, ReviewShortcutActions(onNextFile = actions.onNext)),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.TopCenter) {
            when (state.screen) {
                DiffScreenContent.LOADING -> Column(Modifier.widthIn(max = MAX_WIDTH).padding(PAGE_PADDING)) {
                    DiffSkeleton()
                }

                DiffScreenContent.NOTHING_SAVED -> Column(Modifier.widthIn(max = MAX_WIDTH).padding(PAGE_PADDING)) {
                    NothingSaved()
                }

                DiffScreenContent.GONE -> FileGone()

                DiffScreenContent.FILES -> DiffPager(state, actions, timeZone)
            }
        }
        DiffActionBar(state, actions)
    }
}

/** One file to a page; Next file and Previous file are also TalkBack actions on the pager, so no swipe is needed. */
@Composable
internal fun DiffPager(
    state: DiffUiState,
    actions: DiffActions,
    timeZone: TimeZone,
    maxWidth: Dp = MAX_WIDTH,
    padding: PaddingValues = PAGE_PADDING
) {
    val count by rememberUpdatedState(state.pageCount)
    val pager = rememberPagerState(initialPage = state.page) { count }
    val shows by rememberUpdatedState(actions.onShowPage)
    FollowPage(pager, state.page)
    LaunchedEffect(pager) { snapshotFlow { pager.settledPage }.collect { place -> shows(place) } }
    val next = stringResource(DesignR.string.diff_next_file)
    val previous = stringResource(DesignR.string.diff_previous_file)
    val pagerActions = pagingActions(state.canPage, next, previous, actions)
    HorizontalPager(
        state = pager,
        key = { place -> state.page(place).key },
        modifier = Modifier.fillMaxSize().testTag(DiffTags.PAGER).semantics { customActions = pagerActions }
    ) { place ->
        DiffPageView(state.page(place), timeZone, maxWidth, padding)
    }
}

/** Moves the pager to [page] when Next or Previous changed it rather than a swipe. */
@Composable
private fun FollowPage(pager: PagerState, page: Int) {
    LaunchedEffect(pager, page) {
        if (pager.currentPage != page) pager.animateScrollToPage(page)
    }
}

internal fun pagingActions(
    canPage: Boolean,
    next: String,
    previous: String,
    actions: DiffActions
): List<CustomAccessibilityAction> = if (canPage) {
    listOf(
        CustomAccessibilityAction(next) {
            actions.onNext()
            true
        },
        CustomAccessibilityAction(previous) {
            actions.onPrevious()
            true
        }
    )
} else {
    emptyList()
}

/** One file's page: the offline banner, then the file, or what stands in for it. */
@Composable
private fun DiffPageView(page: DiffPageUi, timeZone: TimeZone, maxWidth: Dp, padding: PaddingValues) {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        LazyColumn(
            modifier = Modifier.widthIn(max = maxWidth).fillMaxWidth().testTag(DiffTags.LIST),
            contentPadding = padding
        ) { pageItems(page, timeZone) }
    }
}

/** What one file's page lists, also the end of the workspace's one scroll on a tablet held upright. */
internal fun LazyListScope.pageItems(page: DiffPageUi, timeZone: TimeZone) {
    page.offlineSince?.let { fetchedAt ->
        item(key = "offline") {
            OfflineBanner(
                fetchedAt = fetchedAt,
                modifier = Modifier.padding(bottom = BLOCK_GAP),
                timeZone = timeZone
            )
        }
    }
    when (page.screen) {
        DiffPageContent.LOADING -> item(key = "loading") { DiffSkeleton() }
        DiffPageContent.NOTHING_SAVED -> item(key = "nothing") { NothingSaved() }
        DiffPageContent.GONE -> item(key = "gone") { FileGone() }
        DiffPageContent.FILE -> page.content?.let { content -> fileItems(content, page) }
    }
}

/** Offline, with no copy of the file on the device. */
@Composable
internal fun NothingSaved() {
    OfflineNotice(stringResource(DesignR.string.now_offline_nothing), Modifier.testTag(DiffTags.NOTHING_SAVED))
}

/** The tags the screen's tests find its parts by. */
internal object DiffTags {
    const val PAGER = "diff-pager"
    const val LIST = "diff-list"
    const val HEADER = "diff-header"
    const val FILE_NOTE = "diff-file-note"
    const val INLINE_NOTE = "diff-inline-note"
    const val CODE = "diff-code"
    const val LINE = "diff-line"
    const val EMPTY = "diff-empty"
    const val CAPPED = "diff-capped"
    const val FOOTER = "diff-footer"
    const val LOADING = "diff-loading"
    const val NOTHING_SAVED = "diff-nothing-saved"
    const val GONE = "diff-gone"
    const val ACTION_BAR = "diff-action-bar"
    const val BACK = "diff-back"
    const val PREVIOUS = "diff-previous"
    const val NEXT = "diff-next"
}

/** The `.scroll`'s padding: 16 at the sides and the bottom, none at the top. */
private val PAGE_PADDING = PaddingValues(start = 16.dp, end = 16.dp, bottom = 16.dp)

/** The space between the page's blocks, the `.scroll`'s gap, which the code box's lines go without. */
internal val BLOCK_GAP = 10.dp
