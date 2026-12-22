package com.stridelikeaboss.feature.review

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.adaptive.WindowAdaptiveInfo
import androidx.compose.material3.adaptive.currentWindowAdaptiveInfoV2
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.ListDetailPane
import com.stridelikeaboss.core.designsystem.component.OfflineNotice
import com.stridelikeaboss.core.designsystem.component.wrapping
import java.util.TimeZone
import kotlinx.coroutines.launch

/** Where the workspace sends the person: the app's shell keeps which review is picked. */
public interface ReviewWorkspaceNavigator {
    /** A row of the queue was tapped. */
    public fun pick(taskId: Int)

    /** The toast's Next, from the review of [taskId]. */
    public fun next(taskId: Int)

    /** The decided review of [taskId] was left, so it is there to come back to no longer. */
    public fun ended(taskId: Int)

    public fun seePlans()

    public fun openOnWeb(taskId: Int)
}

/**
 * The Review destination beside the navigation rail: the queue, and beside it
 * the spec and the files of the [picked] review. The decisions run in the
 * phone screens' own view models, and [workspace] puts their states together.
 */
@Composable
public fun ReviewWorkspaceRoute(
    queue: ReviewQueueViewModel,
    review: ReviewViewModel,
    changes: RequestChangesViewModel,
    diff: DiffViewModel,
    workspace: ReviewWorkspaceViewModel,
    picked: Int?,
    navigator: ReviewWorkspaceNavigator,
    modifier: Modifier = Modifier
) {
    val waiting by queue.uiState.collectAsStateWithLifecycle()
    val state by workspace.uiState.collectAsStateWithLifecycle()
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val activity = LocalContext.current.activity()
    LaunchedEffect(workspace, queue, review, diff, picked, lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) { workspace.follow(queue, review, diff, picked) }
    }
    DisposableEffect(workspace, activity) {
        onDispose { workspace.leave(activity?.isChangingConfigurations == true) }
    }
    if (picked != null) {
        DisposableEffect(diff, activity, picked) {
            diff.enter(picked)
            onDispose { diff.leave(picked, activity?.isChangingConfigurations == true) }
        }
        ReviewEffects(
            viewModel = review,
            changes = changes,
            taskId = picked,
            onOpenFile = { file -> workspace.openFile(file, review, diff) },
            onNext = { navigator.next(picked) },
            onSeePlans = navigator::seePlans,
            onOpenOnWeb = navigator::openOnWeb,
            onDecidedLeft = navigator::ended
        )
    }
    ReviewWorkspaceScreen(
        state = state.forPick(picked),
        queue = waiting,
        actions = remember(queue, review, diff, navigator) { workspaceActions(queue, review, diff, navigator) },
        modifier = modifier
    )
}

private fun workspaceActions(
    queue: ReviewQueueViewModel,
    review: ReviewViewModel,
    diff: DiffViewModel,
    navigator: ReviewWorkspaceNavigator
) = ReviewWorkspaceActions(
    onPick = navigator::pick,
    onRefresh = queue::refresh,
    onOpenFile = review::openFile,
    onReload = review::reload,
    onDecide = review::decide,
    onDismissProblem = review::dismissProblem,
    onDismissPlan = review::dismissPlan,
    onNext = review::next,
    onSeePlans = review::seePlans,
    onOpenOnWeb = review::openOnWeb,
    files = DiffActions(diff::next, diff::previous, diff::showPage)
)

/** What the workspace sends back to the view models. */
internal class ReviewWorkspaceActions(
    val onPick: (Int) -> Unit,
    val onRefresh: () -> Unit,
    val onOpenFile: (ReviewFileRow) -> Unit,
    val onReload: () -> Unit,
    val onDecide: (ReviewDecision) -> Unit,
    val onDismissProblem: () -> Unit,
    val onDismissPlan: () -> Unit,
    val onNext: () -> Unit,
    val onSeePlans: () -> Unit,
    val onOpenOnWeb: () -> Unit,
    val files: DiffActions
)

/** The AndroidTabletReview board: the queue column, and the picked review's spec beside its files. */
@Composable
internal fun ReviewWorkspaceScreen(
    state: ReviewWorkspaceUiState,
    queue: ReviewQueueUiState,
    actions: ReviewWorkspaceActions,
    modifier: Modifier = Modifier,
    adaptiveInfo: WindowAdaptiveInfo = currentWindowAdaptiveInfoV2(),
    timeZone: TimeZone = TimeZone.getDefault()
) {
    ListDetailPane(
        list = { QueueColumn(queue, state.picked, actions.onPick, actions.onRefresh, timeZone = timeZone) },
        detail = { Workspace(state, actions, timeZone) },
        modifier = modifier,
        adaptiveInfo = adaptiveInfo
    )
}

@Composable
private fun Workspace(state: ReviewWorkspaceUiState, actions: ReviewWorkspaceActions, timeZone: TimeZone) {
    val fontScale = LocalDensity.current.fontScale
    BoxWithConstraints(
        Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background).testTag(ReviewWorkspaceTags.WORKSPACE)
    ) {
        val layout = state.layout(maxWidth.value, fontScale)
        val scope = WorkspaceBlockScope(state, layout, fontScale >= LARGEST_SCALE, timeZone, actions)
        val review = state.review.review
        when {
            state.picked == null -> NothingPicked(stringResource(state.placeholder))
            !state.showsReview || review == null -> Waiting(state.review.content)
            scope.besideFile -> SideBySide(review, scope, maxWidth)
            else -> key(state.picked) { Stacked(review, scope, maxWidth) }
        }
    }
}

/** The workspace before a review is picked, or while the queue holds none: one sentence in its middle. */
@Composable
private fun NothingPicked(text: String) {
    Box(
        Modifier.fillMaxSize().navigationBarsPadding().padding(24.dp).testTag(ReviewWorkspaceTags.NOTHING_PICKED),
        contentAlignment = Alignment.Center
    ) {
        Text(
            text = text,
            color = StrideTheme.colors.ink2,
            style = MaterialTheme.typography.bodyLarge.wrapping(),
            textAlign = TextAlign.Center
        )
    }
}

/** The picked review on its way, not saved for offline, or no longer the person's. */
@Composable
private fun Waiting(content: ReviewScreenContent) {
    Column(Modifier.fillMaxSize().navigationBarsPadding().padding(24.dp)) {
        when (content) {
            ReviewScreenContent.UNAVAILABLE -> ReviewUnavailable()

            ReviewScreenContent.NOTHING_SAVED -> OfflineNotice(
                stringResource(DesignR.string.now_offline_nothing),
                Modifier.testTag(ReviewTags.NOTHING_SAVED)
            )

            else -> ReviewSkeleton()
        }
    }
}

/** The board: the header across the workspace, then the spec and the file, which scroll apart. */
@Composable
private fun SideBySide(review: ReviewContent, scope: WorkspaceBlockScope, width: Dp) {
    val state = scope.state
    val bottomInset = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    Column(Modifier.fillMaxSize()) {
        Column(
            modifier = Modifier.fillMaxWidth().padding(start = 24.dp, top = 24.dp, end = 24.dp, bottom = 14.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            for (block in state.headBlocks) WorkspaceBlockContent(block, review, scope, width)
        }
        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
        Row(
            modifier = Modifier.weight(1f).fillMaxWidth().padding(horizontal = 24.dp),
            horizontalArrangement = Arrangement.spacedBy(16.dp)
        ) {
            key(state.picked) {
                LazyColumn(
                    modifier = Modifier.weight(SPEC_WEIGHT).fillMaxHeight().testTag(ReviewWorkspaceTags.SPEC),
                    contentPadding = PaddingValues(top = 16.dp, bottom = 16.dp + bottomInset),
                    verticalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    items(state.specBlocks(scope.layout), key = { block -> block.name }) { block ->
                        WorkspaceBlockContent(block, review, scope, width)
                    }
                }
            }
            Box(Modifier.weight(FILE_WEIGHT).fillMaxHeight()) {
                if (state.showsFile) FilePane(state.diff, scope.actions.files, scope.timeZone, bottomInset)
            }
        }
    }
}

/** The narrow workspace: the header, the spec and the file shown in one scroll. */
@Composable
private fun Stacked(review: ReviewContent, scope: WorkspaceBlockScope, width: Dp) {
    val state = scope.state
    val files = scope.actions.files
    val blocks = state.headBlocks + state.specBlocks(scope.layout)
    val fileItem by rememberUpdatedState(blocks.size)
    val list = rememberLazyListState()
    val scrolling = rememberCoroutineScope()
    val turned = remember(files, list) {
        fun showing(turn: () -> Unit): () -> Unit = {
            turn()
            scrolling.launch { list.animateScrollToItem(fileItem) }
        }
        DiffActions(showing(files.onNext), showing(files.onPrevious), files.onShowPage)
    }
    val opening = scope.opening { row ->
        scope.actions.onOpenFile(row)
        scrolling.launch { list.animateScrollToItem(fileItem) }
    }
    val canPage = state.showsFile && state.diff.canPage
    val turns = pagingActions(
        canPage,
        stringResource(DesignR.string.diff_next_file),
        stringResource(DesignR.string.diff_previous_file),
        turned
    )
    val bottomInset = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        LazyColumn(
            state = list,
            modifier = Modifier
                .widthIn(max = MAX_WIDTH)
                .fillMaxSize()
                .turnsFile(canPage, list, turned.onNext, turned.onPrevious)
                .testTag(ReviewWorkspaceTags.STACKED)
                .semantics { customActions = turns },
            contentPadding = PaddingValues(start = 16.dp, top = 12.dp, end = 16.dp, bottom = 12.dp + bottomInset)
        ) {
            items(blocks, key = { block -> SPEC_KEY + block.name }) { block ->
                Box(Modifier.padding(bottom = 12.dp)) { WorkspaceBlockContent(block, review, opening, width) }
            }
            if (state.showsFile) fileBelow(state.diff, scope.timeZone)
        }
    }
}

/** The tags the workspace's tests find its parts by. */
internal object ReviewWorkspaceTags {
    const val WORKSPACE = "review-workspace"
    const val NOTHING_PICKED = "review-workspace-nothing-picked"
    const val SPEC = "review-workspace-spec"
    const val STACKED = "review-workspace-stacked"
    const val CRITERION = "review-workspace-criterion"
    const val APPROVAL_NOTE = "review-workspace-approval-note"
    const val HEADER_ACTIONS = "review-workspace-header-actions"
}

/** The board's `0.85fr 1.15fr` grid. */
private const val SPEC_WEIGHT = 0.85f
private const val FILE_WEIGHT = 1.15f
