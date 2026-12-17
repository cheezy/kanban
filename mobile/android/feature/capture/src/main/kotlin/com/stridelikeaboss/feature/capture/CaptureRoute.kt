package com.stridelikeaboss.feature.capture

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle

/**
 * The New task sheet the shell shows from its floating button: it opens the
 * form, tells the shell [onSaved] after each save, so the Boards counts change,
 * and [onClose] once the sheet has gone.
 */
@Composable
public fun CaptureRoute(viewModel: CaptureViewModel, onSaved: () -> Unit, onClose: () -> Unit) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val saves by rememberUpdatedState(onSaved)
    val closes by rememberUpdatedState(onClose)
    LaunchedEffect(viewModel) { viewModel.open() }
    LaunchedEffect(viewModel, lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            viewModel.requests.collect { request ->
                when (request) {
                    CaptureEffect.SAVED -> saves()
                    CaptureEffect.CLOSED -> closes()
                }
            }
        }
    }
    CaptureSheet(
        state = state,
        actions = CaptureActions(
            openMenu = viewModel::openMenu,
            closeMenu = viewModel::closeMenu,
            chooseBoard = viewModel::choose,
            chooseKind = viewModel::choose,
            typeTitle = viewModel::typeTitle,
            typeAbout = viewModel::typeAbout,
            save = viewModel::save,
            dismiss = viewModel::dismiss,
            closeNotice = viewModel::dismissNotice,
            reload = viewModel::load
        )
    )
}
