package com.stridelikeaboss.app

import android.os.Bundle
import android.os.Parcel
import androidx.lifecycle.SavedStateHandle
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.app.signin.SignInPhase
import com.stridelikeaboss.app.signin.SignInUiState
import com.stridelikeaboss.core.auth.ApprovalUnlock
import com.stridelikeaboss.core.network.ShellSummary
import com.stridelikeaboss.feature.agents.GoalTitle
import com.stridelikeaboss.feature.boards.TaskTarget
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith

/** What the shell keeps through the app's process ending, and when it shows again. */
@RunWith(AndroidJUnit4::class)
class ShellSavedStateTest {
    @After
    fun resetMain() {
        Dispatchers.resetMain()
    }

    @Test
    fun `each destination's stack comes back in order`() {
        val left = ShellState(
            selected = Destination.AGENTS,
            stacks = ShellState.ROOTS + mapOf(
                over(Destination.NOW, ShellRoute.Review(TASK_ID), ShellRoute.ReviewFile(TASK_ID, 3)),
                over(Destination.AGENTS, ShellRoute.Target(31), ShellRoute.Goal(512), ShellRoute.Task(TASK))
            )
        )

        assertEquals(left, ShellSavedState.read(afterDeath(left)))
    }

    @Test
    fun `a task with no board comes back with none`() {
        val left = ShellState(
            stacks = ShellState.ROOTS + over(Destination.BOARDS, ShellRoute.Task(TaskTarget(TASK_ID)))
        )

        assertEquals(left, ShellSavedState.read(afterDeath(left)))
    }

    @Test
    fun `an open Settings and an open New task sheet come back`() {
        val left = ShellState(settingsOpen = true, sheet = ShellSheet.NEW_TASK)

        assertEquals(left, ShellSavedState.read(afterDeath(left)))
    }

    @Test
    fun `no name, count, file or title is kept`() {
        val left = ShellState(
            person = PERSON,
            waiting = 4,
            fileName = "lib/secret.ex",
            goalTitle = GoalTitle(512, "G512")
        )

        assertEquals(ShellState(), ShellSavedState.read(afterDeath(left)))
        val kept = requireNotNull(afterDeath(left).get<Bundle>(ShellSavedState.KEY))
        val stacks = Destination.entries.map { it.name }.toSet()
        assertEquals(stacks + setOf("selected", "settings", "sheet"), kept.keySet())
    }

    @Test
    fun `a screen this version does not know ends its stack there`() {
        val codes = arrayListOf("target:31", "poster:4", "goal:512")

        assertEquals(listOf(ShellRoute.Target(31)), restoredAgents(codes))
    }

    @Test
    fun `an id that is no number ends its stack there`() {
        assertEquals(listOf(ShellRoute.Goal(512)), restoredAgents(arrayListOf("goal:512", "target:x", "goal:1")))
    }

    @Test
    fun `a task or a file with a part missing ends its stack there`() {
        assertEquals(emptyList<ShellRoute>(), restoredAgents(arrayListOf("task:2701:7:true")))
        assertEquals(emptyList<ShellRoute>(), restoredAgents(arrayListOf("file:2701")))
    }

    @Test
    fun `a first launch restores nothing`() {
        assertNull(ShellSavedState.read(SavedStateHandle()))
    }

    @Test
    fun `an unknown destination opens Now and an unknown sheet none`() {
        val kept = Bundle().apply {
            putString("selected", "POSTERS")
            putString("sheet", "POSTER")
        }

        assertEquals(ShellState(), ShellSavedState.read(handle(kept)))
    }

    @Test
    fun `the router shows what an ended process left once the shell shows`() {
        val router = router(afterDeath(PICKED))

        router.follow(RootScreen.Blank)
        assertEquals(ShellState(), router.uiState.value)

        router.follow(RootScreen.Shell)
        assertEquals(PICKED, router.uiState.value)
    }

    @Test
    fun `signing in again drops what an ended process left`() {
        val router = router(afterDeath(PICKED))

        router.follow(RootScreen.SignIn)
        router.follow(RootScreen.Shell)

        assertEquals(ShellState(), router.uiState.value)
    }

    @Test
    fun `a process that ends again behind the blank root keeps what the first one left`() {
        val handle = afterDeath(PICKED)
        router(handle).follow(RootScreen.Blank)

        assertEquals(PICKED, ShellSavedState.read(reopened(handle)))
    }

    @Test
    fun `what was restored is not put back over where the person went next`() {
        val router = router(afterDeath(PICKED))
        router.follow(RootScreen.Shell)
        router.select(Destination.BOARDS)

        router.follow(RootScreen.Shell)

        assertEquals(Destination.BOARDS, router.uiState.value.selected)
    }

    @Test
    fun `an open Settings an ended process left starts once, with the shell`() = runTest {
        Dispatchers.setMain(StandardTestDispatcher(testScheduler))
        val settings = RecordingSession()
        val other = RecordingSession()
        val shell = ShellViewModel(router(afterDeath(ShellState(settingsOpen = true))), RecordingLive()) {
            error("no route is open")
        }
        val signedIn = SignInPhase.SignedIn(SignInPhase.Access.UNLOCKED)

        shell.follow(
            app = MutableStateFlow(AppUiState.UpToDate),
            signIn = MutableStateFlow(SignInUiState(signedIn, ApprovalUnlock.DEVICE_CREDENTIAL)),
            now = other,
            review = other,
            boards = other,
            capture = other,
            agents = other,
            notify = RecordingNotify(),
            settings = settings
        )
        shell.onForeground()
        testScheduler.advanceUntilIdle()

        assertEquals(true, shell.uiState.value.settingsOpen)
        assertEquals(listOf("start"), settings.calls)
    }

    private fun router(handle: SavedStateHandle): AppRouter =
        AppRouter(handle) { ShellSummary(name = PERSON, waiting = 4) }

    private fun over(destination: Destination, vararg routes: ShellRoute): Pair<Destination, List<ShellRoute>> =
        destination to ShellState.ROOTS.getValue(destination) + routes

    private fun restoredAgents(codes: ArrayList<String>): List<ShellRoute> {
        val kept = Bundle().apply { putStringArrayList(Destination.AGENTS.name, codes) }
        return requireNotNull(ShellSavedState.read(handle(kept))).stacks.getValue(Destination.AGENTS).drop(1)
    }

    private fun handle(kept: Bundle) = SavedStateHandle(mapOf(ShellSavedState.KEY to kept))

    /** The handle a new process gets after Android saved [left] and ended the old one. */
    private fun afterDeath(left: ShellState): SavedStateHandle {
        val handle = SavedStateHandle()
        ShellSavedState.keep(handle) { left }
        return reopened(handle)
    }

    /** What [handle] saves, written to a parcel and read back, as Android hands it to a new process. */
    private fun reopened(handle: SavedStateHandle): SavedStateHandle {
        val saved = handle.savedStateProvider().saveState()
        val parcel = Parcel.obtain()
        parcel.writeBundle(saved)
        parcel.setDataPosition(0)
        val read = requireNotNull(parcel.readBundle(javaClass.classLoader))
        parcel.recycle()
        return SavedStateHandle.createHandle(read, null)
    }

    private companion object {
        const val PERSON = "Alex Example"
        const val TASK_ID = 2701
        val TASK = TaskTarget(TASK_ID, boardId = 7, opensAtComments = true, reviewDecided = true)
        val PICKED = ShellState(
            selected = Destination.AGENTS,
            stacks = ShellState.ROOTS +
                (Destination.AGENTS to listOf(ShellRoute.Home(Destination.AGENTS), ShellRoute.Target(31)))
        )
    }
}
