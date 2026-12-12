package com.stridelikeaboss.app

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import com.stridelikeaboss.app.signin.SignInActions
import com.stridelikeaboss.app.signin.SignInScreen
import com.stridelikeaboss.app.signin.SignInUiState
import com.stridelikeaboss.app.update.UpdateRequiredScreen

/**
 * The app's root, as [RootScreen] decides it: Update required, the Sign in
 * screen, the background alone while the sign-in has not answered, or the
 * shell, with [now] and [review] as Now's and Review's first screens and
 * [reviewDetail] and [reviewFile] as a pushed review and file. Only
 * the shell shows what the server said about the person, so a device that
 * is signed out shows none of it.
 */
@Composable
internal fun StrideApp(
    screen: RootScreen,
    signIn: SignInUiState,
    signInActions: SignInActions,
    shell: ShellState,
    shellActions: ShellActions,
    onOpenStore: (String) -> Unit,
    modifier: Modifier = Modifier,
    now: @Composable () -> Unit = {},
    review: @Composable (wide: Boolean) -> Unit = {},
    reviewDetail: @Composable (taskId: Int) -> Unit = {},
    reviewFile: @Composable (taskId: Int, index: Int) -> Unit = { _, _ -> }
) {
    when (screen) {
        is RootScreen.UpdateRequired ->
            UpdateRequiredScreen(onOpenStore = { onOpenStore(screen.storeLink) }, modifier = modifier)

        RootScreen.SignIn -> SignInScreen(signIn, signInActions, modifier)

        RootScreen.Blank -> Box(modifier.fillMaxSize().background(MaterialTheme.colorScheme.background))

        RootScreen.Shell -> AppShell(shell, shellActions, modifier, now, review, reviewDetail, reviewFile)
    }
}
