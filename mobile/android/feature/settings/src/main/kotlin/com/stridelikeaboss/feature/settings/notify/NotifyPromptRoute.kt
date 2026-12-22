package com.stridelikeaboss.feature.settings.notify

import android.Manifest
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts.RequestPermission
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle

/** Turn on notifications, which the app's root shows until it is answered; it asks Android for the permission. */
@Composable
public fun NotifyPromptRoute(viewModel: NotifyPromptViewModel) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val permission = rememberLauncherForActivityResult(RequestPermission(), viewModel::onPermission)
    LaunchedEffect(viewModel) { viewModel.open() }
    LaunchedEffect(viewModel, lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            viewModel.effects.collect { effect ->
                when (effect) {
                    NotifyEffect.ASK_PERMISSION -> permission.launch(Manifest.permission.POST_NOTIFICATIONS)
                }
            }
        }
    }
    NotifyPromptScreen(
        state = state,
        actions = NotifyPromptActions(
            choose = viewModel::choose,
            setQuietHours = viewModel::setQuietHours,
            turnOn = viewModel::turnOn,
            notNow = viewModel::notNow,
            closeNotice = viewModel::dismissNotice
        )
    )
}
