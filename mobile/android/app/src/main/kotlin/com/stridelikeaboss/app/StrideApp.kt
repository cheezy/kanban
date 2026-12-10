package com.stridelikeaboss.app

import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import com.stridelikeaboss.app.signin.SignInActions
import com.stridelikeaboss.app.signin.SignInScreen
import com.stridelikeaboss.app.signin.SignInUiState
import com.stridelikeaboss.app.update.UpdateRequiredScreen

/**
 * The app's root: the Update required screen in place of everything once the
 * server refuses this version; otherwise the Sign in screen for a device that
 * is not signed in or a person whose plan lacks the app, and the app itself
 * for everyone else and while the token store has not answered.
 */
@Composable
internal fun StrideApp(
    state: AppUiState,
    signIn: SignInUiState,
    signInActions: SignInActions,
    onOpenStore: (String) -> Unit,
    modifier: Modifier = Modifier
) {
    when (state) {
        AppUiState.Placeholder ->
            if (signIn.showsScreen) SignInScreen(signIn, signInActions, modifier) else PlaceholderScreen(modifier)

        is AppUiState.UpdateRequired ->
            UpdateRequiredScreen(onOpenStore = { onOpenStore(state.storeLink) }, modifier = modifier)
    }
}
