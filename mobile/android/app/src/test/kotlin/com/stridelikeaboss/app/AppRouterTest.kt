package com.stridelikeaboss.app

import com.stridelikeaboss.app.signin.SignInPhase
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.network.ShellSummary
import com.stridelikeaboss.feature.agents.GoalTitle
import com.stridelikeaboss.feature.boards.TaskTarget
import com.stridelikeaboss.feature.settings.notify.NotifyGate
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

    /** The root on a device whose notifications prompt was answered. */
    private fun RootScreen.Companion.of(app: AppUiState, phase: SignInPhase): RootScreen =
        of(app, phase, NotifyGate.ANSWERED)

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
    fun `an unanswered prompt shows in the shell's place`() {
        val unlocked = signedIn(SignInPhase.Access.UNLOCKED)
        val unknown = signedIn(SignInPhase.Access.UNKNOWN)

        assertEquals(RootScreen.Notify, RootScreen.of(AppUiState.UpToDate, unlocked, NotifyGate.ASK))
        assertEquals(RootScreen.Notify, RootScreen.of(AppUiState.UpToDate, unknown, NotifyGate.ASK))
    }

    @Test
    fun `the root is blank while the prompt's answer is not read`() {
        val signedIn = signedIn(SignInPhase.Access.UNLOCKED)

        assertEquals(RootScreen.Blank, RootScreen.of(AppUiState.UpToDate, signedIn, NotifyGate.READING))
    }

    @Test
    fun `Sign in, a locked plan and a plan check outrank the prompt`() {
        val phases =
            listOf(SignInPhase.SignedOut(), SignInPhase.Locked, signedIn(SignInPhase.Access.CHECKING))

        assertEquals(
            listOf(RootScreen.SignIn, RootScreen.SignIn, RootScreen.Blank),
            phases.map { phase -> RootScreen.of(AppUiState.UpToDate, phase, NotifyGate.ASK) }
        )
    }

    @Test
    fun `update required outranks the prompt`() {
        val signedIn = signedIn(SignInPhase.Access.UNLOCKED)

        assertEquals(
            RootScreen.UpdateRequired(LINK),
            RootScreen.of(AppUiState.UpdateRequired(LINK), signedIn, NotifyGate.ASK)
        )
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
        router.push(PUSHED, Destination.BOARDS)
        router.select(Destination.BOARDS)
        assertEquals(listOf(home(Destination.BOARDS), PUSHED), router.uiState.value.stack)

        router.select(Destination.BOARDS)

        assertEquals(listOf(home(Destination.BOARDS)), router.uiState.value.stack)
    }

    @Test
    fun `selecting another destination keeps the stack of the one left`() {
        router.push(PUSHED, Destination.BOARDS)
        router.select(Destination.BOARDS)

        router.select(Destination.AGENTS)
        router.select(Destination.BOARDS)

        assertEquals(listOf(home(Destination.BOARDS), PUSHED), router.uiState.value.stack)
    }

    @Test
    fun `a route pushed on a destination that is not selected keeps the selection`() {
        router.push(PUSHED, Destination.BOARDS)

        val shell = router.uiState.value
        assertEquals(Destination.NOW, shell.selected)
        assertEquals(listOf(home(Destination.NOW)), shell.stack)
        assertEquals(listOf(home(Destination.BOARDS), PUSHED), shell.stacks[Destination.BOARDS])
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

        router.push(PUSHED, Destination.REVIEW)
        router.select(Destination.REVIEW)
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
        router.push(PUSHED, Destination.BOARDS)
        router.select(Destination.BOARDS)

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
    fun `beside the rail Review's first screen draws its own title, and a review over it does not`() {
        assertFalse(router.uiState.value.titlesItself(besideRail = true))

        router.select(Destination.REVIEW)
        assertTrue(router.uiState.value.titlesItself(besideRail = true))
        assertFalse(router.uiState.value.titlesItself(besideRail = false))

        router.push(PUSHED, Destination.REVIEW)
        assertFalse(router.uiState.value.titlesItself(besideRail = true))
    }

    @Test
    fun `beside the rail the status columns draw their own titles, and a goal's review does not`() {
        router.select(Destination.AGENTS)
        router.pickGoal(GOAL_ID)
        assertTrue(router.uiState.value.titlesItself(besideRail = true))
        assertFalse(router.uiState.value.titlesItself(besideRail = false))

        router.openReviewHere(TASK_ID)
        assertFalse(router.uiState.value.titlesItself(besideRail = true))
    }

    @Test
    fun `picking a target replaces the goal picked before it`() {
        router.select(Destination.AGENTS)
        router.pickGoal(GOAL_ID)

        router.pickTarget(TARGET_ID)

        assertEquals(listOf(home(Destination.AGENTS), ShellRoute.Target(TARGET_ID)), router.uiState.value.stack)
    }

    @Test
    fun `picking a goal closes a task open over the target picked before it`() {
        router.select(Destination.AGENTS)
        router.pickTarget(TARGET_ID)
        router.openGoal(GOAL_ID)
        router.openTask(TARGET)

        router.pickGoal(GOAL_ID + 1)

        assertEquals(listOf(home(Destination.AGENTS), ShellRoute.Goal(GOAL_ID + 1)), router.uiState.value.stack)
    }

    @Test
    fun `a goal opened from a target lies over it, and back returns to the target`() {
        router.select(Destination.AGENTS)
        router.pickTarget(TARGET_ID)

        router.openGoal(GOAL_ID)
        assertEquals(
            listOf(home(Destination.AGENTS), ShellRoute.Target(TARGET_ID), ShellRoute.Goal(GOAL_ID)),
            router.uiState.value.stack
        )

        router.back()
        assertEquals(listOf(home(Destination.AGENTS), ShellRoute.Target(TARGET_ID)), router.uiState.value.stack)
    }

    @Test
    fun `the avatar and New task show on Now's first screen only`() {
        assertTrue(router.uiState.value.showsNowActions)

        router.push(PUSHED, Destination.NOW)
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
        router.push(PUSHED, Destination.BOARDS)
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
    fun `opening Boards from elsewhere shows its first screen`() {
        router.push(PUSHED, Destination.BOARDS)

        router.openBoards()

        val shell = router.uiState.value
        assertEquals(Destination.BOARDS, shell.selected)
        assertEquals(listOf(home(Destination.BOARDS)), shell.stack)
    }

    @Test
    fun `Agents opens on its first screen, with a target over it closed`() {
        router.select(Destination.AGENTS)
        router.pickTarget(TARGET_ID)
        router.select(Destination.NOW)

        router.openAgents()

        val shell = router.uiState.value
        assertEquals(Destination.AGENTS, shell.selected)
        assertEquals(listOf(home(Destination.AGENTS)), shell.stack)
    }

    @Test
    fun `the back arrow names the targets while a target is on top`() {
        router.select(Destination.AGENTS)
        router.pickTarget(TARGET_ID)

        assertEquals(DesignR.string.shell_back_to_targets, router.uiState.value.backLabel)
    }

    @Test
    fun `the back arrow names the target while its goal is on top`() {
        router.select(Destination.AGENTS)
        router.pickTarget(TARGET_ID)
        router.openGoal(GOAL_ID)

        assertEquals(DesignR.string.shell_back_to_target, router.uiState.value.backLabel)
        assertFalse(router.uiState.value.onTarget)
    }

    @Test
    fun `a goal opened from the Agents board has a plain back arrow`() {
        router.select(Destination.AGENTS)
        router.openGoal(GOAL_ID)

        assertEquals(DesignR.string.shell_back, router.uiState.value.backLabel)
    }

    @Test
    fun `a task over a target's goal has a plain back arrow`() {
        router.select(Destination.AGENTS)
        router.pickTarget(TARGET_ID)
        router.openGoal(GOAL_ID)
        router.openTask(TARGET)

        assertEquals(DesignR.string.shell_back, router.uiState.value.backLabel)
    }

    @Test
    fun `the shown goal's identifier titles the bar while that goal is on top`() {
        router.select(Destination.AGENTS)
        router.openGoal(GOAL_ID)
        assertNull(router.uiState.value.goalIdentifier)

        router.showGoalTitle(GoalTitle(GOAL_ID, "G512"))

        assertEquals("G512", router.uiState.value.goalIdentifier)
    }

    @Test
    fun `another goal's identifier never titles the goal on top`() {
        router.select(Destination.AGENTS)
        router.showGoalTitle(GoalTitle(GOAL_ID + 1, "G513"))
        router.openGoal(GOAL_ID)

        assertNull(router.uiState.value.goalIdentifier)
    }

    @Test
    fun `a task over the goal drops the goal's identifier from the bar`() {
        router.select(Destination.AGENTS)
        router.openGoal(GOAL_ID)
        router.showGoalTitle(GoalTitle(GOAL_ID, "G512"))
        router.openTask(TARGET)

        assertNull(router.uiState.value.goalIdentifier)
    }

    @Test
    fun `a review opened from a goal lies over it, and back returns to the goal`() {
        router.select(Destination.AGENTS)
        router.openGoal(GOAL_ID)

        router.openReviewHere(TASK_ID)

        val shell = router.uiState.value
        assertEquals(Destination.AGENTS, shell.selected)
        assertEquals(
            listOf(home(Destination.AGENTS), ShellRoute.Goal(GOAL_ID), ShellRoute.Review(TASK_ID)),
            shell.stack
        )

        router.back()
        assertEquals(listOf(home(Destination.AGENTS), ShellRoute.Goal(GOAL_ID)), router.uiState.value.stack)
    }

    @Test
    fun `the navigation bar stays under a target, as AndroidTarget draws it`() {
        router.select(Destination.AGENTS)
        router.pickTarget(TARGET_ID)

        assertTrue(router.uiState.value.showsNavigationBar)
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
    fun `any other screen is titled by its destination`() {
        assertEquals(Destination.NOW.label, router.uiState.value.title)

        router.select(Destination.BOARDS)
        assertEquals(Destination.BOARDS.label, router.uiState.value.title)
    }

    @Test
    fun `a task opens over the screen it was opened from, on that destination`() {
        router.push(PUSHED, Destination.BOARDS)
        router.select(Destination.BOARDS)

        router.openTask(TARGET)

        val shell = router.uiState.value
        assertEquals(Destination.BOARDS, shell.selected)
        assertEquals(listOf(home(Destination.BOARDS), PUSHED, ShellRoute.Task(TARGET)), shell.stack)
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
        router.push(PUSHED, Destination.BOARDS)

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

    @Test
    fun `a route opens over its destination's first screen, not over what showed there`() {
        router.push(PUSHED, Destination.BOARDS)

        router.open(ShellRoute.Task(TARGET), Destination.BOARDS)

        val shell = router.uiState.value
        assertEquals(Destination.BOARDS, shell.selected)
        assertEquals(listOf(home(Destination.BOARDS), ShellRoute.Task(TARGET)), shell.stack)
    }

    @Test
    fun `a route with no screen of its own opens the destination's first screen`() {
        router.push(PUSHED, Destination.NOW)
        router.select(Destination.AGENTS)

        router.open(null, Destination.NOW)

        val shell = router.uiState.value
        assertEquals(Destination.NOW, shell.selected)
        assertEquals(listOf(home(Destination.NOW)), shell.stack)
    }

    @Test
    fun `a route leaves the other destinations where they were`() {
        router.push(PUSHED, Destination.BOARDS)

        router.open(ShellRoute.Review(TASK_ID), Destination.REVIEW)

        assertEquals(
            listOf(home(Destination.BOARDS), PUSHED),
            router.uiState.value.stacks.getValue(Destination.BOARDS)
        )
    }

    @Test
    fun `a route closes Settings, which would cover it`() {
        router.openSettings()

        router.open(null, Destination.NOW)

        assertFalse(router.uiState.value.settingsOpen)
    }

    @Test
    fun `a route keeps an open New task sheet with its draft`() {
        router.openNewTask()

        router.open(ShellRoute.Review(TASK_ID), Destination.REVIEW)

        assertEquals(ShellSheet.NEW_TASK, router.uiState.value.sheet)
    }

    private fun signedIn(access: SignInPhase.Access) = SignInPhase.SignedIn(access)

    private fun home(destination: Destination) = ShellRoute.Home(destination)

    private companion object {
        const val LINK = "https://play.google.com/store/apps/details?id=com.stridelikeaboss.app"
        const val OTHER_TASK_ID = 2719
        const val TASK_ID = 2701
        const val NEXT_TASK_ID = 2690
        const val TARGET_ID = 31
        const val GOAL_ID = 512
        const val FILE_INDEX = 2
        const val FILE_NAME = "admin.html.heex"
        val PUSHED = ShellRoute.Task(TaskTarget(OTHER_TASK_ID, boardId = 7))
        val TARGET = TaskTarget(TASK_ID, boardId = 7)
    }
}
