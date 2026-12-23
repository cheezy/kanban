package com.stridelikeaboss.feature.review

import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.launch

/**
 * What the review screen and the tablet's workspace share around the review
 * of [taskId]: it is opened and kept out of screenshots, its requests reach
 * these callbacks, and the Request changes sheet opens over it, again after
 * the app's process ended. A decided review left goes to [onDecidedLeft].
 * Call it with no `key`, so the window stays secure between reviews.
 */
@Composable
internal fun ReviewEffects(
    viewModel: ReviewViewModel,
    changes: RequestChangesViewModel,
    taskId: Int,
    onOpenFile: (ReviewFile) -> Unit,
    onNext: () -> Unit,
    onSeePlans: () -> Unit,
    onOpenOnWeb: (Int) -> Unit,
    onDecidedLeft: (Int) -> Unit = {}
) {
    val sheet by changes.uiState.collectAsStateWithLifecycle()
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val activity = LocalContext.current.activity()
    val opens by rememberUpdatedState(onOpenFile)
    val nexts by rememberUpdatedState(onNext)
    val plans by rememberUpdatedState(onSeePlans)
    val webs by rememberUpdatedState(onOpenOnWeb)
    LaunchedEffect(viewModel, taskId) { viewModel.open(taskId) }
    DisposableEffect(viewModel, changes, activity, taskId) {
        viewModel.enter(taskId)
        changes.enter(taskId)
        onDispose {
            val changing = activity?.isChangingConfigurations == true
            viewModel.leave(taskId, changing) { onDecidedLeft(taskId) }
            changes.leave(taskId, changing)
        }
    }
    LaunchedEffect(viewModel, changes, lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            launch { changes.settled.collect(viewModel::settleChanges) }
            launch { viewModel.uiState.collect { shown -> shown.changesTarget?.let(changes::resume) } }
            viewModel.requests.collect { request ->
                when (request) {
                    is ReviewEffect.OpenFile -> opens(request.file)
                    is ReviewEffect.RequestChanges -> changes.open(request.target)
                    ReviewEffect.CloseChanges -> changes.close()
                    ReviewEffect.Next -> nexts()
                    ReviewEffect.SeePlans -> plans()
                    is ReviewEffect.OpenOnWeb -> webs(request.taskId)
                }
            }
        }
    }
    SecureWindow()
    RequestChangesSheet(
        sheet,
        remember(changes) {
            RequestChangesActions(
                onType = changes::type,
                onAdd = changes::add,
                onSend = changes::send,
                onDismiss = changes::dismiss,
                onDismissPlan = changes::dismissPlan,
                onSeePlans = { plans() }
            )
        }
    )
}
