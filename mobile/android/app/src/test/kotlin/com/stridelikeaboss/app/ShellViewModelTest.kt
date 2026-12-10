package com.stridelikeaboss.app

import com.stridelikeaboss.app.signin.SignInPhase
import com.stridelikeaboss.app.signin.SignInUiState
import com.stridelikeaboss.core.auth.ApprovalUnlock
import com.stridelikeaboss.core.network.ShellSummary
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test

class ShellViewModelTest {
    // One scheduler for Main and the test body, so runTest drives the view model's scope.
    private val main = StandardTestDispatcher()
    private var loads = 0
    private val viewModel = ShellViewModel(
        AppRouter {
            loads += 1
            ShellSummary(name = "Alex Example", waiting = loads)
        }
    )
    private val app = MutableStateFlow<AppUiState>(AppUiState.UpToDate)
    private val signIn = MutableStateFlow(signIn(SignInPhase.SignedIn(SignInPhase.Access.UNLOCKED)))

    @Before
    fun setMain() {
        Dispatchers.setMain(main)
    }

    @After
    fun resetMain() {
        Dispatchers.resetMain()
    }

    @Test
    fun `the summary loads once when the shell starts showing`() = runTest(main) {
        viewModel.follow(app, signIn)
        viewModel.follow(app, signIn)
        testScheduler.advanceUntilIdle()

        assertEquals(RootScreen.Shell, viewModel.screen.value)
        assertEquals(1, loads)
        assertEquals(1, viewModel.uiState.value.waiting)
    }

    @Test
    fun `coming back to the front loads the summary again while the shell shows`() = runTest(main) {
        viewModel.follow(app, signIn)
        testScheduler.advanceUntilIdle()

        viewModel.onBackground()
        viewModel.onForeground()
        testScheduler.advanceUntilIdle()

        assertEquals(2, loads)
        assertEquals(2, viewModel.uiState.value.waiting)
    }

    @Test
    fun `a second return to the front with no stop between loads nothing more`() = runTest(main) {
        viewModel.follow(app, signIn)
        testScheduler.advanceUntilIdle()

        viewModel.onBackground()
        viewModel.onForeground()
        testScheduler.advanceUntilIdle()
        viewModel.onForeground()
        testScheduler.advanceUntilIdle()

        assertEquals(2, loads)
    }

    @Test
    fun `the start a new configuration brings loads nothing`() = runTest(main) {
        viewModel.follow(app, signIn)
        testScheduler.advanceUntilIdle()

        viewModel.onForeground()
        testScheduler.advanceUntilIdle()

        assertEquals(1, loads)
    }

    @Test
    fun `coming back to the front loads nothing while another screen shows`() = runTest(main) {
        signIn.value = signIn(SignInPhase.SignedOut())
        viewModel.follow(app, signIn)
        testScheduler.advanceUntilIdle()

        viewModel.onBackground()
        viewModel.onForeground()
        testScheduler.advanceUntilIdle()

        assertEquals(0, loads)
    }

    @Test
    fun `the root shows blank until the token store answers, then the shell with its summary loaded`() = runTest(main) {
        signIn.value = signIn(SignInPhase.Starting)
        viewModel.follow(app, signIn)
        assertEquals(RootScreen.Blank, viewModel.screen.value)

        signIn.value = signIn(SignInPhase.SignedIn(SignInPhase.Access.UNLOCKED))
        testScheduler.advanceUntilIdle()

        assertEquals(RootScreen.Shell, viewModel.screen.value)
        assertEquals(1, viewModel.uiState.value.waiting)
    }

    @Test
    fun `a sign-out while the app is away clears every destination`() = runTest(main) {
        viewModel.follow(app, signIn)
        testScheduler.advanceUntilIdle()
        viewModel.actions.select(Destination.AGENTS)
        viewModel.actions.openNewTask()
        viewModel.onBackground()

        signIn.value = signIn(SignInPhase.SignedOut())
        testScheduler.advanceUntilIdle()

        assertEquals(RootScreen.SignIn, viewModel.screen.value)
        assertEquals(ShellState(), viewModel.uiState.value)
    }

    @Test
    fun `the root follows only the first pair it is given`() = runTest(main) {
        signIn.value = signIn(SignInPhase.SignedOut())
        viewModel.follow(app, signIn)
        viewModel.follow(MutableStateFlow(AppUiState.UpdateRequired(LINK)), signIn)
        assertEquals(RootScreen.SignIn, viewModel.screen.value)
        testScheduler.advanceUntilIdle()
        assertEquals(RootScreen.SignIn, viewModel.screen.value)

        app.value = AppUiState.UpdateRequired(LINK)
        testScheduler.advanceUntilIdle()

        assertEquals(RootScreen.UpdateRequired(LINK), viewModel.screen.value)
    }

    private fun signIn(phase: SignInPhase) = SignInUiState(phase, ApprovalUnlock.DEVICE_CREDENTIAL)

    private companion object {
        const val LINK = "https://play.google.com/store/apps/details?id=com.stridelikeaboss.app"
    }
}
