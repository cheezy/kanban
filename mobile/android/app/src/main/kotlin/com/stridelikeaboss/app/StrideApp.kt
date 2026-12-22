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
import com.stridelikeaboss.feature.boards.TaskTarget

/**
 * The app's root, as [RootScreen] decides it: Update required, the Sign in
 * screen, the background alone while the sign-in has not answered, the
 * notifications prompt, or the shell, with its destinations' first screens,
 * pushed screens, the New task sheet and Settings as slots. Only the shell
 * shows what the server said about the person, so a device that is signed out
 * shows none of it.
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
    review: @Composable () -> Unit = {},
    reviewWorkspace: @Composable (picked: Int?) -> Unit = {},
    boards: @Composable () -> Unit = {},
    reviewDetail: @Composable (taskId: Int) -> Unit = {},
    reviewFile: @Composable (taskId: Int, index: Int) -> Unit = { _, _ -> },
    task: @Composable (TaskTarget) -> Unit = {},
    newTask: @Composable () -> Unit = {},
    agents: ShellAgents = ShellAgents(),
    notify: @Composable () -> Unit = {},
    settings: @Composable () -> Unit = {}
) {
    when (screen) {
        is RootScreen.UpdateRequired ->
            UpdateRequiredScreen(onOpenStore = { onOpenStore(screen.storeLink) }, modifier = modifier)

        RootScreen.SignIn -> SignInScreen(signIn, signInActions, modifier)

        RootScreen.Blank -> Box(modifier.fillMaxSize().background(MaterialTheme.colorScheme.background))

        RootScreen.Notify -> notify()

        RootScreen.Shell -> AppShell(
            shell,
            shellActions,
            modifier,
            now,
            review,
            reviewWorkspace,
            boards,
            reviewDetail,
            reviewFile,
            task,
            newTask,
            agents,
            settings
        )
    }
}
