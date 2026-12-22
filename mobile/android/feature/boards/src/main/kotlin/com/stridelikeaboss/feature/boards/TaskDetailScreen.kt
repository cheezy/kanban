package com.stridelikeaboss.feature.boards

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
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
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.OfflineBanner
import com.stridelikeaboss.core.designsystem.component.OfflineNotice
import java.util.TimeZone

/**
 * The read-only task [target] over [viewModel]. Open on the web and Older
 * comments are on the web hand the board and task ids to [onOpenOnWeb], which
 * opens the task's page in a Custom Tab.
 */
@Composable
public fun TaskRoute(
    viewModel: TaskDetailViewModel,
    target: TaskTarget,
    onOpenOnWeb: (boardId: Int, taskId: Int) -> Unit,
    modifier: Modifier = Modifier
) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val activity = LocalContext.current.activity()
    val webs by rememberUpdatedState(onOpenOnWeb)
    LaunchedEffect(viewModel, target) { viewModel.open(target) }
    DisposableEffect(viewModel, activity, target) {
        onDispose { viewModel.leave(target, activity?.isChangingConfigurations == true) }
    }
    LaunchedEffect(viewModel, lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            viewModel.requests.collect { request ->
                when (request) {
                    is TaskEffect.OpenOnWeb -> webs(request.boardId, request.taskId)
                }
            }
        }
    }
    TaskDetailScreen(
        state = state,
        onOpenOnWeb = viewModel::openOnWeb,
        onDidScroll = viewModel::didScroll,
        modifier = modifier
    )
}

/**
 * The AndroidTask board: the header, the notices, then the description,
 * criteria, key files, security considerations and comments, each a card;
 * or that the task is gone, with Open on the web.
 */
@Composable
internal fun TaskDetailScreen(
    state: TaskDetailUiState,
    onOpenOnWeb: () -> Unit,
    onDidScroll: () -> Unit,
    modifier: Modifier = Modifier,
    timeZone: TimeZone = TimeZone.getDefault()
) {
    val list = rememberLazyListState()
    val bottomInset = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    val scrolled by rememberUpdatedState(onDidScroll)
    LaunchedEffect(state.pendingScroll, state.commentsIndex) {
        if (state.pendingScroll && state.commentsIndex >= 0) {
            list.scrollToItem(state.commentsIndex)
            scrolled()
        }
    }
    Box(modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        LazyColumn(
            state = list,
            modifier = Modifier.widthIn(max = MAX_WIDTH).fillMaxSize().testTag(TaskTags.LIST),
            contentPadding = listPadding(bottomInset),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            for (item in state.items) {
                item(key = item.name) { TaskListItem(item, state, onOpenOnWeb, timeZone) }
            }
        }
    }
}

@Composable
private fun TaskListItem(item: TaskItem, state: TaskDetailUiState, onOpenOnWeb: () -> Unit, timeZone: TimeZone) {
    val task = state.task
    when (item) {
        TaskItem.OFFLINE -> state.offlineSince?.let { fetchedAt ->
            OfflineBanner(fetchedAt = fetchedAt, timeZone = timeZone)
        }

        TaskItem.LOADING -> LoadingSkeleton()

        TaskItem.NOTHING_SAVED -> OfflineNotice(
            stringResource(DesignR.string.now_offline_nothing),
            Modifier.testTag(TaskTags.NOTHING_SAVED)
        )

        TaskItem.GONE -> TaskGone(state.canOpenOnWeb, onOpenOnWeb)

        else -> task?.let { shown -> TaskSection(item, shown, state, onOpenOnWeb, timeZone) }
    }
}

@Composable
private fun LoadingSkeleton() {
    val label = stringResource(DesignR.string.task_loading)
    Column(
        modifier = Modifier.fillMaxWidth().clearAndSetSemantics {
            contentDescription = label
            testTag = TaskTags.LOADING
        },
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        for (height in SKELETON_HEIGHTS) {
            Box(
                Modifier
                    .fillMaxWidth()
                    .height(height)
                    .background(StrideTheme.colors.surfaceSunken, MaterialTheme.shapes.large)
            )
        }
    }
}

/** The list's padding, with the navigation bar's inset under it. */
private fun listPadding(bottomInset: Dp): PaddingValues =
    PaddingValues(start = 16.dp, top = 16.dp, end = 16.dp, bottom = 16.dp + bottomInset)

/** The activity this context belongs to, through any wrappers. */
internal tailrec fun Context.activity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.activity()
    else -> null
}

/** The `.scroll`'s width on a tablet, as the Review screen keeps it. */
internal val MAX_WIDTH = 640.dp

private val SKELETON_HEIGHTS = listOf(72.dp, 120.dp, 96.dp)

/** The tags the task screen's tests find its parts by. */
internal object TaskTags {
    const val LIST = "task-list"
    const val LOADING = "task-loading"
    const val NOTHING_SAVED = "task-nothing-saved"
    const val GONE = "task-gone"
    const val OPEN_ON_WEB = "task-open-on-web"
    const val OLDER_COMMENTS = "task-older-comments"
    const val TITLE = "task-title"
    const val DECIDED = "task-decided"
    const val ARCHIVED = "task-archived"
    const val COMMENTS = "task-comments"
    const val COMMENTS_RING = "task-comments-ring"
}
