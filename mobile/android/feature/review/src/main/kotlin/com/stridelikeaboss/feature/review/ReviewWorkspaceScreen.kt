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
import androidx.compose.runtime.snapshotFlow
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
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.launch

/** Where the workspace sends the person: the app's shell keeps which review is picked. */
public interface ReviewWorkspaceNavigator {
    /** A row of the queue was tapped. */
    public fun pick(taskId: Int)

    /** The toast's Next, from the review of [taskId]. */
    public fun next(taskId: Int)

    /** The decided review of [taskId] was left, so it is there to come back to no longer. */
    public fun ended(taskId: Int)

    /** File [index] lies over the review of [taskId] once the window folds to one column, or none does. */
    public fun showsFile(taskId: Int, index: Int?)

    public fun seePlans()

    public fun openOnWeb(taskId: Int)
}

/**
 * The Review destination beside the navigation rail: the queue, and beside it
 * the spec and the files of the [picked] review. The decisions run in the
 * phone screens' own view models, and [workspace] puts their states together.
 * [covered] says a sheet of the shell's is open, which turns the shortcuts off.
 */
@Composable
public fun ReviewWorkspaceRoute(
    queue: ReviewQueueViewModel,
    review: ReviewViewModel,
    changes: RequestChangesViewModel,
    diff: DiffViewModel,
    workspace: ReviewWorkspaceViewModel,
    picked: Int?,
    covered: Boolean,
    navigator: ReviewWorkspaceNavigator,
    modifier: Modifier = Modifier
) {
    val waiting by queue.uiState.collectAsStateWithLifecycle()
    val state by workspace.uiState.collectAsStateWithLifecycle()
    val sheet by changes.uiState.collectAsStateWithLifecycle()
    val shown = state.forPick(picked)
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
        val file = shown.fileOver(deciding = sheet.open)
        // Until the files come, the shell keeps the file the phone's screens or an ended process left.
        if (shown.knowsFiles) LaunchedEffect(navigator, picked, file) { navigator.showsFile(picked, file) }
    }
    ReviewWorkspaceScreen(
        state = shown,
        queue = waiting,
        actions = remember(queue, review, diff, navigator) { workspaceActions(queue, review, diff, navigator) },
        modifier = modifier,
        shortcuts = shown.shortcuts(waiting, blocked = covered || sheet.open)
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
    timeZone: TimeZone = TimeZone.getDefault(),
    shortcuts: ReviewShortcuts = ReviewShortcuts()
) {
    ListDetailPane(
        list = { QueueColumn(queue, state.picked, actions.onPick, actions.onRefresh, timeZone = timeZone) },
        detail = { Workspace(state, actions, timeZone) },
        modifier = modifier.reviewShortcuts(
            shortcuts,
            ReviewShortcutActions(actions.onPick, actions.files.onNext, actions.onDecide)
        ),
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

/** The board: the header across the workspace, then the spec and the file, which scroll apart, over the footer. */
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
                    contentPadding = PaddingValues(vertical = 16.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    items(state.specBlocks(scope.layout), key = { block -> block.name }) { block ->
                        WorkspaceBlockContent(block, review, scope, width)
                    }
                }
            }
            Box(Modifier.weight(FILE_WEIGHT).fillMaxHeight()) {
                if (state.showsFile) FilePane(state.diff, scope.actions.files, scope.timeZone)
            }
        }
        ShortcutFooter(
            state.showsApprovalNote,
            PaddingValues(start = 24.dp, top = 10.dp, end = 24.dp, bottom = 18.dp + bottomInset)
        )
    }
}

/** The narrow workspace: the header, the spec, the file shown and the footer in one scroll. */
@Composable
private fun Stacked(review: ReviewContent, scope: WorkspaceBlockScope, width: Dp) {
    val state = scope.state
    val files = scope.actions.files
    val blocks = state.headBlocks + state.specBlocks(scope.layout)
    val fileItem by rememberUpdatedState(blocks.size)
    val page by rememberUpdatedState(state.diff.page)
    val list = rememberLazyListState()
    val scrolling = rememberCoroutineScope()
    // A turned page starts at the file's top, whichever of F, a drag and TalkBack turned it. A new version of the
    // files starts over from its first page, which is no turn.
    LaunchedEffect(list, state.diff.filesVersion) {
        snapshotFlow { page }.drop(1).collectLatest { list.animateScrollToItem(fileItem) }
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
        files
    )
    val bottomInset = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        LazyColumn(
            state = list,
            modifier = Modifier
                .widthIn(max = MAX_WIDTH)
                .fillMaxSize()
                .turnsFile(canPage, list, files.onNext, files.onPrevious)
                .testTag(ReviewWorkspaceTags.STACKED)
                .semantics { customActions = turns },
            contentPadding = PaddingValues(start = 16.dp, top = 12.dp, end = 16.dp, bottom = 12.dp + bottomInset)
        ) {
            items(blocks, key = { block -> SPEC_KEY + block.name }) { block ->
                Box(Modifier.padding(bottom = 12.dp)) { WorkspaceBlockContent(block, review, opening, width) }
            }
            if (state.showsFile) fileBelow(state.diff, scope.timeZone)
            // The list's own padding is the rest of the footer's.
            item(key = SPEC_KEY + ReviewWorkspaceTags.FOOTER) {
                ShortcutFooter(
                    state.showsApprovalNote,
                    PaddingValues(top = 10.dp, bottom = 6.dp),
                    Modifier.padding(top = 12.dp)
                )
            }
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
    const val FOOTER = "review-workspace-footer"
}

/** The board's `0.85fr 1.15fr` grid. */
private const val SPEC_WEIGHT = 0.85f
private const val FILE_WEIGHT = 1.15f
