package com.stridelikeaboss.app

import com.stridelikeaboss.app.signin.SignInPhase
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.network.ShellSummary
import com.stridelikeaboss.feature.boards.TaskTarget
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AppRouterTest {
    private val loaded = ShellSummary(name = "Alex Example", waiting = 4)
    private val router = AppRouter { loaded }

    @Test
    fun `signed out shows Sign in`() {
        assertEquals(RootScreen.SignIn, RootScreen.of(AppUiState.UpToDate, SignInPhase.SignedOut()))
    }

    @Test
    fun `signing in and a locked plan show Sign in`() {
        assertEquals(RootScreen.SignIn, RootScreen.of(AppUiState.UpToDate, SignInPhase.SigningIn))
        assertEquals(RootScreen.SignIn, RootScreen.of(AppUiState.UpToDate, SignInPhase.Locked))
    }

    @Test
    fun `the root is blank while the token store or the plan check has not answered`() {
        assertEquals(RootScreen.Blank, RootScreen.of(AppUiState.UpToDate, SignInPhase.Starting))
        assertEquals(RootScreen.Blank, RootScreen.of(AppUiState.UpToDate, signedIn(SignInPhase.Access.CHECKING)))
    }

    @Test
    fun `an unlocked plan or one the server could not check shows the shell`() {
        assertEquals(RootScreen.Shell, RootScreen.of(AppUiState.UpToDate, signedIn(SignInPhase.Access.UNLOCKED)))
        assertEquals(RootScreen.Shell, RootScreen.of(AppUiState.UpToDate, signedIn(SignInPhase.Access.UNKNOWN)))
    }

    @Test
    fun `update required outranks sign in, which outranks the shell`() {
        val refused = AppUiState.UpdateRequired(LINK)

        assertEquals(RootScreen.UpdateRequired(LINK), RootScreen.of(refused, SignInPhase.SignedOut()))
        assertEquals(RootScreen.UpdateRequired(LINK), RootScreen.of(refused, SignInPhase.Starting))
        assertEquals(RootScreen.UpdateRequired(LINK), RootScreen.of(refused, signedIn(SignInPhase.Access.UNLOCKED)))
        assertEquals(RootScreen.SignIn, RootScreen.of(AppUiState.UpToDate, SignInPhase.Locked))
    }

    @Test
    fun `the shell opens on Now with every destination at its first screen`() {
        val shell = router.uiState.value

        assertEquals(Destination.NOW, shell.selected)
        assertEquals(Destination.entries.associateWith { listOf(ShellRoute.Home(it)) }, shell.stacks)
        assertFalse(shell.settingsOpen)
        assertNull(shell.sheet)
    }

    @Test
    fun `selecting a destination resets its back stack`() {
        router.push(BOARD, Destination.BOARDS)
        router.select(Destination.BOARDS)
        assertEquals(listOf(home(Destination.BOARDS), BOARD), router.uiState.value.stack)

        router.select(Destination.BOARDS)

        assertEquals(listOf(home(Destination.BOARDS)), router.uiState.value.stack)
    }

    @Test
    fun `selecting another destination keeps the stack of the one left`() {
        router.push(BOARD, Destination.BOARDS)
        router.select(Destination.BOARDS)

        router.select(Destination.AGENTS)
        router.select(Destination.BOARDS)

        assertEquals(listOf(home(Destination.BOARDS), BOARD), router.uiState.value.stack)
    }

    @Test
    fun `a route pushed on a destination that is not selected keeps the selection`() {
        router.push(BOARD, Destination.BOARDS)

        val shell = router.uiState.value
        assertEquals(Destination.NOW, shell.selected)
        assertEquals(listOf(home(Destination.NOW)), shell.stack)
        assertEquals(listOf(home(Destination.BOARDS), BOARD), shell.stacks[Destination.BOARDS])
    }

    @Test
    fun `the Now badge shows the decisions count`() = runTest {
        router.follow(RootScreen.Shell)
        router.refresh()

        val shell = router.uiState.value
        assertEquals(4, shell.badge(Destination.NOW))
        assertEquals("Alex Example", shell.person)
        assertEquals(
            listOf(null, null, null),
            listOf(Destination.REVIEW, Destination.BOARDS, Destination.AGENTS).map(shell::badge)
        )
    }

    @Test
    fun `no decisions waiting shows no badge`() {
        assertNull(ShellState(waiting = 0).badge(Destination.NOW))
    }

    @Test
    fun `an older summary that lands after a newer one is dropped`() = runTest {
        val older = CompletableDeferred<ShellSummary>()
        val newer = CompletableDeferred<ShellSummary>()
        val answers = ArrayDeque(listOf(older, newer))
        val router = AppRouter { answers.removeFirst().await() }
        router.follow(RootScreen.Shell)
        val first = launch { router.refresh() }
        runCurrent()
        val second = launch { router.refresh() }
        runCurrent()

        newer.complete(ShellSummary(name = "Alex Example", waiting = 2))
        second.join()
        older.complete(ShellSummary(name = "Sam Older", waiting = 9))
        first.join()

        assertEquals(2, router.uiState.value.waiting)
        assertEquals("Alex Example", router.uiState.value.person)
    }

    @Test
    fun `back goes to Now from another destination's first screen only`() {
        assertFalse(ShellState().backGoesToNow)
        assertTrue(ShellState(selected = Destination.REVIEW).backGoesToNow)

        router.openBacklog(BOARD_ID)
        assertFalse(router.uiState.value.backGoesToNow)
    }

    @Test
    fun `back does not go to Now while Settings is open`() {
        assertFalse(ShellState(selected = Destination.AGENTS, settingsOpen = true).backGoesToNow)
    }

    @Test
    fun `a summary the server could not give keeps the badge and name that showed`() = runTest {
        var answer = loaded
        val router = AppRouter { answer }
        router.follow(RootScreen.Shell)
        router.refresh()

        answer = ShellSummary(name = null, waiting = null)
        router.refresh()

        assertEquals(4, router.uiState.value.waiting)
        assertEquals("Alex Example", router.uiState.value.person)
    }

    @Test
    fun `system back from another destination's root returns to Now`() {
        router.select(Destination.REVIEW)

        assertTrue(router.back())

        assertEquals(Destination.NOW, router.uiState.value.selected)
    }

    @Test
    fun `system back pops a pushed route before it leaves the destination`() {
        router.openBacklog(BOARD_ID)

        assertTrue(router.back())

        assertEquals(Destination.BOARDS, router.uiState.value.selected)
        assertEquals(listOf(home(Destination.BOARDS)), router.uiState.value.stack)
    }

    @Test
    fun `system back from Now's root is left to the system`() {
        assertFalse(router.back())

        assertEquals(ShellState(), router.uiState.value)
    }

    @Test
    fun `system back closes Settings before anything under it`() {
        router.select(Destination.AGENTS)
        router.openSettings()

        assertTrue(router.back())

        assertFalse(router.uiState.value.settingsOpen)
        assertEquals(Destination.AGENTS, router.uiState.value.selected)
    }

    @Test
    fun `the New task sheet opens and closes`() {
        router.openNewTask()
        assertEquals(ShellSheet.NEW_TASK, router.uiState.value.sheet)

        router.closeSheet()

        assertNull(router.uiState.value.sheet)
    }

    @Test
    fun `only Review's first screen draws its own title`() {
        assertFalse(router.uiState.value.titleInPane)

        router.select(Destination.REVIEW)
        assertTrue(router.uiState.value.titleInPane)

        router.push(BOARD, Destination.REVIEW)
        assertFalse(router.uiState.value.titleInPane)
    }

    @Test
    fun `the avatar and New task show on Now's first screen only`() {
        assertTrue(router.uiState.value.showsNowActions)

        router.push(BOARD, Destination.NOW)
        assertFalse(router.uiState.value.showsNowActions)

        router.select(Destination.NOW)
        router.select(Destination.REVIEW)
        assertFalse(router.uiState.value.showsNowActions)
    }

    @Test
    fun `sign-out clears every destination and drops a late answer`() = runTest {
        val answer = CompletableDeferred<ShellSummary>()
        val router = AppRouter { answer.await() }
        router.follow(RootScreen.Shell)
        router.push(BOARD, Destination.BOARDS)
        router.select(Destination.AGENTS)
        router.openSettings()
        router.openNewTask()
        val late = launch { router.refresh() }
        runCurrent()

        router.follow(RootScreen.SignIn)
        answer.complete(loaded)
        late.join()

        assertEquals(ShellState(), router.uiState.value)
    }

    @Test
    fun `the summary loads when the shell starts showing and not again while it shows`() {
        assertFalse(router.follow(RootScreen.Blank))
        assertTrue(router.follow(RootScreen.Shell))
        assertFalse(router.follow(RootScreen.Shell))
        assertFalse(router.follow(RootScreen.SignIn))
        assertTrue(router.follow(RootScreen.Shell))
    }

    @Test
    fun `open backlog routes to the board's Backlog column`() {
        router.push(ShellRoute.Board(OTHER_BOARD_ID, BoardColumn.DONE), Destination.BOARDS)

        router.openBacklog(BOARD_ID)

        val shell = router.uiState.value
        assertEquals(Destination.BOARDS, shell.selected)
        assertEquals(listOf(home(Destination.BOARDS), ShellRoute.Board(BOARD_ID, BoardColumn.BACKLOG)), shell.stack)
    }

    @Test
    fun `a review opened from Now is titled Review, and so is its file`() {
        router.openReview(TASK_ID)
        assertEquals(Destination.NOW, router.uiState.value.selected)
        assertEquals(Destination.REVIEW.label, router.uiState.value.title)

        router.openReviewFile(TASK_ID, FILE_INDEX)
        val shell = router.uiState.value
        assertEquals(
            listOf(home(Destination.NOW), ShellRoute.Review(TASK_ID), ShellRoute.ReviewFile(TASK_ID, FILE_INDEX)),
            shell.stack
        )
        assertEquals(Destination.REVIEW.label, shell.title)
    }

    @Test
    fun `next after an approval replaces the review with the next one`() {
        router.openReview(TASK_ID)

        router.nextReview(NEXT_TASK_ID)

        assertEquals(listOf(home(Destination.NOW), ShellRoute.Review(NEXT_TASK_ID)), router.uiState.value.stack)
    }

    @Test
    fun `next with no other review goes back from the review`() {
        router.openReview(TASK_ID)

        router.nextReview(null)

        assertEquals(listOf(home(Destination.NOW)), router.uiState.value.stack)
    }

    @Test
    fun `the file's name titles the top bar only while the file is on top`() {
        router.openReview(TASK_ID)
        router.showFileName(FILE_NAME)
        assertNull(router.uiState.value.fileTitle)

        router.openReviewFile(TASK_ID, FILE_INDEX)
        assertEquals(FILE_NAME, router.uiState.value.fileTitle)

        router.back()
        assertNull(router.uiState.value.fileTitle)
    }

    @Test
    fun `the back arrow names the review only while one of its files is on top`() {
        router.openReview(TASK_ID)
        assertEquals(DesignR.string.shell_back, router.uiState.value.backLabel)

        router.openReviewFile(TASK_ID, FILE_INDEX)
        assertEquals(DesignR.string.shell_back_to_review, router.uiState.value.backLabel)

        router.back()
        assertEquals(DesignR.string.shell_back, router.uiState.value.backLabel)
    }

    @Test
    fun `the navigation bar hides under a review and its file and shows again on the way back`() {
        assertTrue(router.uiState.value.showsNavigationBar)

        router.openReview(TASK_ID)
        assertFalse(router.uiState.value.showsNavigationBar)

        router.openReviewFile(TASK_ID, FILE_INDEX)
        assertFalse(router.uiState.value.showsNavigationBar)

        router.back()
        router.back()
        assertTrue(router.uiState.value.showsNavigationBar)
    }

    @Test
    fun `a pushed board keeps the navigation bar`() {
        router.push(BOARD, Destination.BOARDS)
        router.select(Destination.BOARDS)
        assertTrue(router.uiState.value.showsNavigationBar)
    }

    @Test
    fun `any other screen is titled by its destination`() {
        assertEquals(Destination.NOW.label, router.uiState.value.title)

        router.push(BOARD, Destination.BOARDS)
        router.select(Destination.BOARDS)
        assertEquals(Destination.BOARDS.label, router.uiState.value.title)
    }

    @Test
    fun `a task opens over the screen it was opened from, on that destination`() {
        router.push(BOARD, Destination.BOARDS)
        router.select(Destination.BOARDS)

        router.openTask(TARGET)

        val shell = router.uiState.value
        assertEquals(Destination.BOARDS, shell.selected)
        assertEquals(listOf(home(Destination.BOARDS), BOARD, ShellRoute.Task(TARGET)), shell.stack)
        assertEquals(listOf(home(Destination.NOW)), shell.stacks.getValue(Destination.NOW))
    }

    @Test
    fun `a task is titled Task and goes back to the screen under it`() {
        router.openTask(TARGET)
        assertEquals(DesignR.string.task_title, router.uiState.value.title)

        assertTrue(router.back())
        assertEquals(listOf(home(Destination.NOW)), router.uiState.value.stack)
        assertEquals(Destination.NOW.label, router.uiState.value.title)
    }

    @Test
    fun `a task opened from a board names Boards on its back arrow`() {
        router.select(Destination.BOARDS)
        router.push(BOARD, Destination.BOARDS)

        router.openTask(TARGET)

        assertEquals(DesignR.string.shell_back_to_boards, router.uiState.value.backLabel)
    }

    @Test
    fun `a task opened from Now has a plain back arrow`() {
        router.openTask(TARGET)

        assertEquals(DesignR.string.shell_back, router.uiState.value.backLabel)
    }

    @Test
    fun `the navigation bar hides under a task and shows again on the way back`() {
        router.openTask(TARGET)
        assertFalse(router.uiState.value.showsNavigationBar)

        router.back()
        assertTrue(router.uiState.value.showsNavigationBar)
    }

    @Test
    fun `the task route carries the ids and flags, never the task`() {
        val target = TaskTarget(TASK_ID, boardId = 12, opensAtComments = true, reviewDecided = true)

        router.openTask(target)

        assertEquals(ShellRoute.Task(target), router.uiState.value.stack.last())
    }

    private fun signedIn(access: SignInPhase.Access) = SignInPhase.SignedIn(access)

    private fun home(destination: Destination) = ShellRoute.Home(destination)

    private companion object {
        const val LINK = "https://play.google.com/store/apps/details?id=com.stridelikeaboss.app"
        const val BOARD_ID = 7L
        const val OTHER_BOARD_ID = 9L
        const val TASK_ID = 2701
        const val NEXT_TASK_ID = 2690
        const val FILE_INDEX = 2
        const val FILE_NAME = "admin.html.heex"
        val BOARD = ShellRoute.Board(BOARD_ID, BoardColumn.READY)
        val TARGET = TaskTarget(TASK_ID, boardId = 7)
    }
}
