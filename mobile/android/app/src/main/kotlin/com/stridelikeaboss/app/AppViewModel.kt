package com.stridelikeaboss.app

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.stridelikeaboss.core.network.AppUpdateState
import com.stridelikeaboss.core.network.UpdateRequired
import dagger.hilt.android.lifecycle.HiltViewModel
import javax.inject.Inject
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn

/** The app root's state: the app, or Update required once the server refuses this version. */
@HiltViewModel
internal class AppViewModel(required: StateFlow<UpdateRequired?>) : ViewModel() {
    @Inject
    constructor(update: AppUpdateState) : this(update.required)

    val uiState: StateFlow<AppUiState> = required
        .map(AppUiState::of)
        .stateIn(
            viewModelScope,
            SharingStarted.WhileSubscribed(STOP_TIMEOUT_MILLIS),
            AppUiState.of(required.value)
        )

    private companion object {
        const val STOP_TIMEOUT_MILLIS = 5_000L
    }
}
