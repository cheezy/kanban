package com.stridelikeaboss.app

import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.stridelikeaboss.app.signin.SignInUiState
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.core.network.ShellSummarySource
import dagger.hilt.android.lifecycle.HiltViewModel
import java.util.Optional
import javax.inject.Inject
import javax.inject.Provider
import kotlin.jvm.optionals.getOrNull
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch

/**
 * Holds the app root's screen and the shell's [AppRouter] for the activity,
 * so the back stacks and an open sheet outlive a new configuration: a
 * rotation, a fold or a window resized beside another app.
 */
@HiltViewModel
internal class ShellViewModel(private val router: AppRouter) : ViewModel() {
    @Inject
    constructor(app: Provider<ShellSummarySource>, stub: Optional<StubShellSource>, launch: SavedStateHandle) :
        this(AppRouter(stub.getOrNull()?.summary(launch.get<String>(SignInViewModel.STUB_EXTRA)) ?: app.get()))

    private val root = MutableStateFlow<RootScreen>(RootScreen.Blank)
    private var following: Job? = null
    private var away = false

    /** What fills the app's window, as [RootScreen.of] decides it. */
    val screen: StateFlow<RootScreen> = root.asStateFlow()

    val uiState: StateFlow<ShellState> = router.uiState

    val actions: ShellActions = router

    /**
     * Decides the root's screen from [app] and [signIn] for as long as this
     * view model lives, in the background too, so a sign-out clears the shell
     * while the app is away. Only the first call starts it: a new activity
     * after a new configuration finds it running.
     */
    fun follow(app: StateFlow<AppUiState>, signIn: StateFlow<SignInUiState>) {
        if (following != null) return
        root.value = RootScreen.of(app.value, signIn.value.phase)
        following = viewModelScope.launch {
            combine(app, signIn) { update, person -> RootScreen.of(update, person.phase) }
                .distinctUntilChanged()
                .collect { screen ->
                    root.value = screen
                    if (router.follow(screen)) refresh()
                }
        }
    }

    /** Notes that the app left the front, so the next return loads the summary again. */
    fun onBackground() {
        away = true
    }

    /**
     * Loads the summary again when the app comes back to the front with the
     * shell showing; the start a new configuration brings is no return.
     */
    fun onForeground() {
        if (away && router.showsShell) refresh()
        away = false
    }

    private fun refresh() {
        viewModelScope.launch { router.refresh() }
    }
}
