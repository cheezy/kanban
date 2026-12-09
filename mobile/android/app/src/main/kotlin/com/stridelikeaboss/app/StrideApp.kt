package com.stridelikeaboss.app

import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import com.stridelikeaboss.app.update.UpdateRequiredScreen

/**
 * The app's root: the Update required screen in place of everything once the
 * server refuses this version, otherwise the app.
 */
@Composable
internal fun StrideApp(state: AppUiState, onOpenStore: (String) -> Unit, modifier: Modifier = Modifier) {
    when (state) {
        AppUiState.Placeholder -> PlaceholderScreen(modifier)

        is AppUiState.UpdateRequired ->
            UpdateRequiredScreen(onOpenStore = { onOpenStore(state.storeLink) }, modifier = modifier)
    }
}
