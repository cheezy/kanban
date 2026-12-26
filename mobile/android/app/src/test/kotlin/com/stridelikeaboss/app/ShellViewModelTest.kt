package com.stridelikeaboss.app

import app.cash.turbine.test
import com.stridelikeaboss.app.route.Route
import com.stridelikeaboss.app.route.RouteDestination
import com.stridelikeaboss.app.route.RouteSource
import com.stridelikeaboss.app.signin.SignInPhase
import com.stridelikeaboss.app.signin.SignInUiState
import com.stridelikeaboss.core.auth.ApprovalUnlock
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.network.ShellSummary
import com.stridelikeaboss.feature.agents.AgentsSession
import com.stridelikeaboss.feature.agents.GoalTitle
import com.stridelikeaboss.feature.boards.BoardsSession
import com.stridelikeaboss.feature.boards.TaskTarget
import com.stridelikeaboss.feature.capture.CaptureSession
import com.stridelikeaboss.feature.now.NowSession
import com.stridelikeaboss.feature.review.ReviewSession
import com.stridelikeaboss.feature.settings.notify.NotifyGate
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import kotlinx.coroutines.withContext
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test

class ShellViewModelTest {
    // One scheduler for Main and the test body, so runTest drives the view model's scope.
    private val main = StandardTestDispatcher()
    private var loads = 0
    private val live = RecordingLive()
    private val now = RecordingSession()
    private val review = RecordingSession()
    private val boards = RecordingSession()
    private val capture = RecordingSession()
    private val agents = RecordingSession()
    private val notify = RecordingNotify()
    private val settings = RecordingSession()
    private val viewModel = ShellViewModel(
        AppRouter {
            loads += 1
            ShellSummary(name = "Alex Example", waiting = loads)
        },
        live,
        ::checked
    )

    /** What the check answers for each route, and the routes it was asked about. */
    private val destinations = mutableMapOf<Route, suspend () -> RouteDestination>()
    private val asked = mutableListOf<Route>()

    private suspend fun checked(route: Route): RouteDestination {
        asked += route
        return destinations.getValue(route)()
    }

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
        viewModel.follow(app, signIn, now, review, boards)
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        assertEquals(RootScreen.Shell, viewModel.screen.value)
        assertEquals(1, loads)
        assertEquals(1, viewModel.uiState.value.waiting)
    }

    @Test
    fun `coming back to the front loads the summary again while the shell shows`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        viewModel.onBackground()
        viewModel.onForeground()
        testScheduler.advanceUntilIdle()

        assertEquals(2, loads)
        assertEquals(2, viewModel.uiState.value.waiting)
    }

    @Test
    fun `a second return to the front with no stop between loads nothing more`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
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
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        viewModel.onForeground()
        testScheduler.advanceUntilIdle()

        assertEquals(1, loads)
    }

    @Test
    fun `coming back to the front loads nothing while another screen shows`() = runTest(main) {
        signIn.value = signIn(SignInPhase.SignedOut())
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        viewModel.onBackground()
        viewModel.onForeground()
        testScheduler.advanceUntilIdle()

        assertEquals(0, loads)
    }

    @Test
    fun `the root shows blank until the token store answers, then the shell with its summary loaded`() = runTest(main) {
        signIn.value = signIn(SignInPhase.Starting)
        viewModel.follow(app, signIn, now, review, boards)
        assertEquals(RootScreen.Blank, viewModel.screen.value)

        signIn.value = signIn(SignInPhase.SignedIn(SignInPhase.Access.UNLOCKED))
        testScheduler.advanceUntilIdle()

        assertEquals(RootScreen.Shell, viewModel.screen.value)
        assertEquals(1, viewModel.uiState.value.waiting)
    }

    @Test
    fun `a sign-out while the app is away clears every destination`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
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
        viewModel.follow(app, signIn, now, review, boards)
        viewModel.follow(MutableStateFlow(AppUiState.UpdateRequired(LINK)), signIn, now, review, boards)
        assertEquals(RootScreen.SignIn, viewModel.screen.value)
        testScheduler.advanceUntilIdle()
        assertEquals(RootScreen.SignIn, viewModel.screen.value)

        app.value = AppUiState.UpdateRequired(LINK)
        testScheduler.advanceUntilIdle()

        assertEquals(RootScreen.UpdateRequired(LINK), viewModel.screen.value)
    }

    @Test
    fun `the live channel resumes when the shell starts showing`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        assertEquals(listOf("resume"), live.calls)
    }

    @Test
    fun `the live channel stays stopped when the shell starts showing while the app is away`() = runTest(main) {
        signIn.value = signIn(SignInPhase.Starting)
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()
        viewModel.onBackground()

        signIn.value = signIn(SignInPhase.SignedIn(SignInPhase.Access.UNLOCKED))
        testScheduler.advanceUntilIdle()

        assertEquals(listOf("stop", "stop"), live.calls)
    }

    @Test
    fun `the live channel stops in the background and resumes back in front`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        viewModel.onBackground()
        viewModel.onForeground()

        assertEquals(listOf("resume", "stop", "resume"), live.calls)
    }

    @Test
    fun `the live channel does not resume back in front while another screen shows`() = runTest(main) {
        signIn.value = signIn(SignInPhase.SignedOut())
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        viewModel.onBackground()
        viewModel.onForeground()

        assertEquals(listOf("forget", "stop"), live.calls)
    }

    @Test
    fun `the start a new configuration brings does not resume the live channel again`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        viewModel.onForeground()

        assertEquals(listOf("resume"), live.calls)
    }

    @Test
    fun `a sign-out forgets the live channel's last states`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        signIn.value = signIn(SignInPhase.SignedOut())
        testScheduler.advanceUntilIdle()

        assertEquals(listOf("resume", "forget"), live.calls)
    }

    @Test
    fun `update required stops the live channel`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        app.value = AppUiState.UpdateRequired(LINK)
        testScheduler.advanceUntilIdle()

        assertEquals(listOf("resume", "stop"), live.calls)
    }

    @Test
    fun `Now starts when the shell starts showing`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        assertEquals(listOf("start"), now.calls)
    }

    @Test
    fun `Now loads again back in front and not after a new configuration`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        viewModel.onForeground()
        viewModel.onBackground()
        viewModel.onForeground()

        assertEquals(listOf("start", "start"), now.calls)
    }

    @Test
    fun `a sign-out forgets what Now showed`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        signIn.value = signIn(SignInPhase.SignedOut())
        testScheduler.advanceUntilIdle()

        assertEquals(listOf("start", "forget"), now.calls)
    }

    @Test
    fun `the Review queue starts with the shell and loads again back in front`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        viewModel.onForeground()
        viewModel.onBackground()
        viewModel.onForeground()

        assertEquals(listOf("start", "start"), review.calls)
    }

    @Test
    fun `a sign-out forgets the Review queue`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        signIn.value = signIn(SignInPhase.SignedOut())
        testScheduler.advanceUntilIdle()

        assertEquals(listOf("start", "forget"), review.calls)
    }

    @Test
    fun `Boards starts with the shell and loads again back in front`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        viewModel.onForeground()
        viewModel.onBackground()
        viewModel.onForeground()

        assertEquals(listOf("start", "start"), boards.calls)
    }

    @Test
    fun `a sign-out forgets Boards`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        signIn.value = signIn(SignInPhase.SignedOut())
        testScheduler.advanceUntilIdle()

        assertEquals(listOf("start", "forget"), boards.calls)
    }

    @Test
    fun `Agents starts with the shell and loads again back in front`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        viewModel.onForeground()
        viewModel.onBackground()
        viewModel.onForeground()

        assertEquals(listOf("start", "start"), agents.calls)
    }

    @Test
    fun `a sign-out forgets Agents`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        signIn.value = signIn(SignInPhase.SignedOut())
        testScheduler.advanceUntilIdle()

        assertEquals(listOf("start", "forget"), agents.calls)
    }

    @Test
    fun `a goal opens over the Agents board, titled Goal`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()
        viewModel.actions.select(Destination.AGENTS)

        viewModel.openGoal(512)

        val shell = viewModel.uiState.value
        assertEquals(listOf(ShellRoute.Home(Destination.AGENTS), ShellRoute.Goal(512)), shell.stack)
        assertEquals(DesignR.string.goal_title, shell.title)
        assertEquals(false, shell.showsAgentsActions)
    }

    @Test
    fun `a goal's identifier titles the bar once the goal shows`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()
        viewModel.actions.select(Destination.AGENTS)
        viewModel.openGoal(512)

        viewModel.showGoalTitle(GoalTitle(512, "G512"))

        assertEquals("G512", viewModel.uiState.value.goalIdentifier)
    }

    @Test
    fun `a goal's review opens over the goal`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()
        viewModel.actions.select(Destination.AGENTS)
        viewModel.openGoal(512)

        viewModel.openReviewHere(2608)

        assertEquals(
            listOf(ShellRoute.Home(Destination.AGENTS), ShellRoute.Goal(512), ShellRoute.Review(2608)),
            viewModel.uiState.value.stack
        )
    }

    @Test
    fun `a target opens over the Agents board, titled Target`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()
        viewModel.actions.select(Destination.AGENTS)

        viewModel.pickTarget(31)

        val shell = viewModel.uiState.value
        assertEquals(listOf(ShellRoute.Home(Destination.AGENTS), ShellRoute.Target(31)), shell.stack)
        assertEquals(DesignR.string.target_title, shell.title)
        assertEquals(false, shell.showsAgentsActions)
    }

    @Test
    fun `Show Goals leaves a target for the Agents board`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()
        viewModel.actions.select(Destination.AGENTS)
        viewModel.pickTarget(31)

        viewModel.openAgents()

        assertEquals(listOf(ShellRoute.Home(Destination.AGENTS)), viewModel.uiState.value.stack)
    }

    @Test
    fun `Now does not start while another screen shows`() = runTest(main) {
        app.value = AppUiState.UpdateRequired(LINK)
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        viewModel.onBackground()
        viewModel.onForeground()

        assertEquals(emptyList<String>(), now.calls)
    }

    @Test
    fun `a Review card's review opens over Now`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()
        viewModel.actions.select(Destination.AGENTS)

        viewModel.openReview(2701)

        assertEquals(Destination.NOW, viewModel.uiState.value.selected)
        assertEquals(
            listOf(ShellRoute.Home(Destination.NOW), ShellRoute.Review(2701)),
            viewModel.uiState.value.stack
        )
    }

    @Test
    fun `next after an approval opens the review the queue names after it`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()
        viewModel.openReview(2701)
        review.next = 2690

        viewModel.openNextReview(2701)

        assertEquals("nextAfter 2701", review.calls.last())
        assertEquals(ShellRoute.Review(2690), viewModel.uiState.value.stack.last())
    }

    @Test
    fun `a review J or K names replaces the one on top, and back still goes to where it was opened`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()
        viewModel.openReview(2701)

        viewModel.showReview(2694)

        assertEquals(
            listOf(ShellRoute.Home(Destination.NOW), ShellRoute.Review(2694)),
            viewModel.uiState.value.stack
        )
    }

    @Test
    fun `the workspace's Next picks the review the queue names after the one decided`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()
        viewModel.pickReview(2701)
        review.next = 2690

        viewModel.pickNextReview(2701)

        assertEquals("nextAfter 2701", review.calls.last())
        assertEquals(2690, viewModel.uiState.value.pickedReview)
    }

    @Test
    fun `a decided review that was left is picked no longer, whatever the queue holds next`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()
        viewModel.pickReview(2701)
        review.next = 2690

        viewModel.endReview(2701)

        assertEquals(null, viewModel.uiState.value.pickedReview)
    }

    @Test
    fun `a sign-out forgets the board New task last saved to`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards, capture, agents)
        testScheduler.advanceUntilIdle()

        signIn.value = signIn(SignInPhase.SignedOut())
        testScheduler.advanceUntilIdle()

        assertEquals(listOf("forget"), capture.calls)
    }

    @Test
    fun `a Ready card's board opens on its Backlog`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        viewModel.openBacklog(12)

        assertEquals(Destination.BOARDS, viewModel.uiState.value.selected)
        assertEquals(listOf(ShellRoute.Home(Destination.BOARDS)), viewModel.uiState.value.stack)
        assertEquals("openBacklog 12", boards.calls.last())
    }

    @Test
    fun `a task opens over the destination that shows`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()
        viewModel.actions.select(Destination.AGENTS)
        val target = TaskTarget(2701, boardId = 12, opensAtComments = true)

        viewModel.openTask(target)

        assertEquals(Destination.AGENTS, viewModel.uiState.value.selected)
        assertEquals(
            listOf(ShellRoute.Home(Destination.AGENTS), ShellRoute.Task(target)),
            viewModel.uiState.value.stack
        )
    }

    @Test
    fun `nothing starts behind the notifications prompt`() = runTest(main) {
        notify.gate.value = NotifyGate.ASK
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        assertEquals(RootScreen.Notify, viewModel.screen.value)
        assertEquals(0, loads)
        assertEquals(listOf("stop"), live.calls)
        assertEquals(emptyList<String>(), now.calls + review.calls + boards.calls + agents.calls + notify.calls)
    }

    @Test
    fun `answering the prompt shows the shell and starts it once`() = runTest(main) {
        notify.gate.value = NotifyGate.ASK
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        notify.gate.value = NotifyGate.ANSWERED
        testScheduler.advanceUntilIdle()

        assertEquals(RootScreen.Shell, viewModel.screen.value)
        assertEquals(1, loads)
        assertEquals(listOf("start"), now.calls)
        assertEquals(listOf("start"), notify.calls)
    }

    @Test
    fun `the root shows blank until the prompt's answer is read`() = runTest(main) {
        notify.gate.value = NotifyGate.READING
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        assertEquals(RootScreen.Blank, viewModel.screen.value)
        assertEquals(0, loads)
    }

    @Test
    fun `the push token is looked at with the shell and back in front, and not after a new configuration`() =
        runTest(main) {
            viewModel.follow(app, signIn, now, review, boards)
            testScheduler.advanceUntilIdle()

            viewModel.onForeground()
            viewModel.onBackground()
            viewModel.onForeground()

            assertEquals(listOf("start", "start"), notify.calls)
        }

    @Test
    fun `a sign-out from the prompt forgets its choices and shows Sign in`() = runTest(main) {
        notify.gate.value = NotifyGate.ASK
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        signIn.value = signIn(SignInPhase.SignedOut())
        testScheduler.advanceUntilIdle()

        assertEquals(RootScreen.SignIn, viewModel.screen.value)
        assertEquals(listOf("forget"), notify.calls)
    }

    @Test
    fun `signing in again on a device that answered shows no prompt`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()
        signIn.value = signIn(SignInPhase.SignedOut())
        testScheduler.advanceUntilIdle()

        signIn.value = signIn(SignInPhase.SignedIn(SignInPhase.Access.UNLOCKED))
        testScheduler.advanceUntilIdle()

        assertEquals(RootScreen.Shell, viewModel.screen.value)
        assertEquals(listOf("start", "forget", "start"), notify.calls)
    }

    private fun signIn(phase: SignInPhase) = SignInUiState(phase, ApprovalUnlock.DEVICE_CREDENTIAL)

    @Test
    fun `Settings starts when it opens and not with the shell`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()
        assertEquals(emptyList<String>(), settings.calls)

        viewModel.actions.openSettings()
        testScheduler.advanceUntilIdle()

        assertEquals(listOf("start"), settings.calls)
    }

    @Test
    fun `leaving Settings closes it, and opening it again starts it again`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()
        viewModel.actions.openSettings()
        testScheduler.advanceUntilIdle()

        viewModel.actions.back()
        testScheduler.advanceUntilIdle()
        viewModel.actions.openSettings()
        testScheduler.advanceUntilIdle()

        assertEquals(listOf("start", "close", "start"), settings.calls)
    }

    @Test
    fun `an open Settings loads again back in front`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()
        viewModel.actions.openSettings()
        testScheduler.advanceUntilIdle()

        viewModel.onBackground()
        viewModel.onForeground()
        testScheduler.advanceUntilIdle()

        assertEquals(listOf("start", "start"), settings.calls)
    }

    @Test
    fun `a closed Settings loads nothing back in front`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        viewModel.onBackground()
        viewModel.onForeground()
        testScheduler.advanceUntilIdle()

        assertEquals(emptyList<String>(), settings.calls)
    }

    @Test
    fun `a sign-out forgets Settings and leaves it closed for the next person`() = runTest(main) {
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()
        viewModel.actions.openSettings()
        testScheduler.advanceUntilIdle()

        signIn.value = signIn(SignInPhase.SignedOut())
        testScheduler.advanceUntilIdle()

        assertEquals(1, settings.calls.count { call -> call == "forget" })
        assertEquals(false, viewModel.uiState.value.settingsOpen)
    }

    @Test
    fun `a route to a screen opens it on its destination`() = runTest(main) {
        destinations[REVIEW] = { REVIEW_SCREEN }
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        viewModel.open(REVIEW)
        testScheduler.advanceUntilIdle()

        assertEquals(Destination.REVIEW, viewModel.uiState.value.selected)
        assertEquals(ShellRoute.Review(2701), viewModel.uiState.value.stack.last())
    }

    @Test
    fun `a route to a card opens Now's first screen and focuses the card`() = runTest(main) {
        destinations[Route.Now()] = { RouteDestination.Now("claim-2702") }
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()
        viewModel.openReview(2690)

        viewModel.open(Route.Now())
        testScheduler.advanceUntilIdle()

        assertEquals(true, viewModel.uiState.value.atRoot)
        assertEquals(listOf("start", "focus claim-2702"), now.calls)
    }

    @Test
    fun `a route that came before the shell shows waits for it`() = runTest(main) {
        destinations[REVIEW] = { REVIEW_SCREEN }
        signIn.value = signIn(SignInPhase.Starting)
        viewModel.follow(app, signIn, now, review, boards)
        viewModel.open(REVIEW)
        testScheduler.advanceUntilIdle()
        assertEquals(emptyList<Route>(), asked)

        signIn.value = signIn(SignInPhase.SignedIn(SignInPhase.Access.UNLOCKED))
        testScheduler.advanceUntilIdle()

        assertEquals(ShellRoute.Review(2701), viewModel.uiState.value.stack.last())
    }

    @Test
    fun `a route that came at Sign in opens after it, once`() = runTest(main) {
        destinations[REVIEW] = { REVIEW_SCREEN }
        signIn.value = signIn(SignInPhase.SignedOut())
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()
        viewModel.open(REVIEW)

        signIn.value = signIn(SignInPhase.SignedIn(SignInPhase.Access.UNLOCKED))
        testScheduler.advanceUntilIdle()
        signIn.value = signIn(SignInPhase.SignedOut())
        testScheduler.advanceUntilIdle()
        signIn.value = signIn(SignInPhase.SignedIn(SignInPhase.Access.UNLOCKED))
        testScheduler.advanceUntilIdle()

        assertEquals(listOf<Route>(REVIEW), asked)
        assertEquals(Destination.NOW, viewModel.uiState.value.selected)
    }

    @Test
    fun `only the latest of the routes that wait opens`() = runTest(main) {
        destinations[REVIEW] = { REVIEW_SCREEN }
        viewModel.open(Route.Now())
        viewModel.open(REVIEW)

        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        assertEquals(listOf<Route>(REVIEW), asked)
    }

    @Test
    fun `a newer route drops the older one's check`() = runTest(main) {
        val answer = CompletableDeferred<RouteDestination>()
        destinations[REVIEW] = { answer.await() }
        destinations[Route.Now()] = { RouteDestination.Now() }
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        viewModel.open(REVIEW)
        testScheduler.advanceUntilIdle()
        viewModel.open(Route.Now())
        answer.complete(REVIEW_SCREEN)
        testScheduler.advanceUntilIdle()

        assertEquals(Destination.NOW, viewModel.uiState.value.selected)
    }

    @Test
    fun `a sign-out during the check opens nothing for the next person`() = runTest(main) {
        val answer = CompletableDeferred<RouteDestination>()
        destinations[REVIEW] = { answer.await() }
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()
        viewModel.open(REVIEW)
        testScheduler.advanceUntilIdle()

        signIn.value = signIn(SignInPhase.SignedOut())
        testScheduler.advanceUntilIdle()
        signIn.value = signIn(SignInPhase.SignedIn(SignInPhase.Access.UNLOCKED))
        testScheduler.advanceUntilIdle()
        answer.complete(REVIEW_SCREEN)
        testScheduler.advanceUntilIdle()

        assertEquals(Destination.NOW, viewModel.uiState.value.selected)
    }

    @Test
    fun `the same route twice opens twice`() = runTest(main) {
        destinations[REVIEW] = { REVIEW_SCREEN }
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()
        viewModel.open(REVIEW)
        testScheduler.advanceUntilIdle()
        viewModel.actions.back()

        viewModel.open(REVIEW)
        testScheduler.advanceUntilIdle()

        assertEquals(ShellRoute.Review(2701), viewModel.uiState.value.stack.last())
    }

    @Test
    fun `a check that answers after a sign-out stopped it opens nothing for the next person`() = runTest(main) {
        val answer = CompletableDeferred<RouteDestination>()
        destinations[REVIEW] = { withContext(NonCancellable) { answer.await() } }
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()
        viewModel.open(REVIEW)
        testScheduler.advanceUntilIdle()

        signIn.value = signIn(SignInPhase.SignedOut())
        testScheduler.advanceUntilIdle()
        signIn.value = signIn(SignInPhase.SignedIn(SignInPhase.Access.UNLOCKED))
        testScheduler.advanceUntilIdle()
        answer.complete(REVIEW_SCREEN)
        testScheduler.advanceUntilIdle()

        assertEquals(Destination.NOW, viewModel.uiState.value.selected)
    }

    @Test
    fun `a route to a board shows Boards on it, from its first screen`() = runTest(main) {
        destinations[Route.Board(12)] = { RouteDestination.Board(12) }
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()
        viewModel.actions.select(Destination.BOARDS)
        viewModel.openTask(TaskTarget(2690))

        viewModel.open(Route.Board(12))
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(ShellRoute.Home(Destination.BOARDS)), viewModel.uiState.value.stack)
        assertEquals(listOf("start", "openBoard 12"), boards.calls)
    }

    @Test
    fun `a waiting agent's push shows the Agents side of Agents`() = runTest(main) {
        destinations[Route.Agents] = { RouteDestination.Agents }
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        viewModel.open(Route.Agents)
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(ShellRoute.Home(Destination.AGENTS)), viewModel.uiState.value.stack)
        assertEquals(listOf("start", "selectAgents"), agents.calls)
    }

    @Test
    fun `a target that is gone after a push shows the Goals side of Agents`() = runTest(main) {
        val target = Route.Target(31, RouteSource.PUSH)
        destinations[target] = { RouteDestination.Goals }
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        viewModel.open(target)
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(ShellRoute.Home(Destination.AGENTS)), viewModel.uiState.value.stack)
        assertEquals(listOf("start", "selectGoals"), agents.calls)
    }

    @Test
    fun `a target that is gone after a link shows the Targets side of Agents`() = runTest(main) {
        val target = Route.Target(31, RouteSource.LINK)
        destinations[target] = { RouteDestination.Targets }
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        viewModel.open(target)
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(ShellRoute.Home(Destination.AGENTS)), viewModel.uiState.value.stack)
        assertEquals(listOf("start", "selectTargets"), agents.calls)
    }

    @Test
    fun `a route to the web asks for its page once and leaves the shell as it is`() = runTest(main) {
        destinations[Route.Board(12)] = { RouteDestination.Web(WEB_PAGE) }
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()
        viewModel.actions.select(Destination.AGENTS)
        val before = viewModel.uiState.value

        viewModel.open(Route.Board(12))
        testScheduler.advanceUntilIdle()

        viewModel.webPages.test {
            assertEquals(WEB_PAGE, awaitItem())
            expectNoEvents()
        }
        viewModel.webPages.test { expectNoEvents() }
        assertEquals(before, viewModel.uiState.value)
    }

    @Test
    fun `a web page still waiting at a sign-out never opens for the next person`() = runTest(main) {
        destinations[Route.Board(12)] = { RouteDestination.Web(WEB_PAGE) }
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()
        viewModel.open(Route.Board(12))
        testScheduler.advanceUntilIdle()

        signIn.value = signIn(SignInPhase.SignedOut())
        testScheduler.advanceUntilIdle()

        viewModel.webPages.test { expectNoEvents() }
    }

    @Test
    fun `a route closes Settings and keeps an open New task`() = runTest(main) {
        destinations[REVIEW] = { REVIEW_SCREEN }
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()
        viewModel.actions.openNewTask()
        viewModel.actions.openSettings()

        viewModel.open(REVIEW)
        testScheduler.advanceUntilIdle()

        val shell = viewModel.uiState.value
        assertEquals(false, shell.settingsOpen)
        assertEquals(ShellSheet.NEW_TASK, shell.sheet)
        assertEquals(ShellRoute.Review(2701), shell.stack.last())
    }

    @Test
    fun `a route at the notifications prompt puts it aside and opens`() = runTest(main) {
        destinations[REVIEW] = { REVIEW_SCREEN }
        notify.gate.value = NotifyGate.ASK
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        viewModel.open(REVIEW)
        testScheduler.advanceUntilIdle()

        assertEquals("putAside", notify.calls.firstOrNull())
        assertEquals(RootScreen.Shell, viewModel.screen.value)
        assertEquals(ShellRoute.Review(2701), viewModel.uiState.value.stack.last())
    }

    @Test
    fun `a route that waited for the sign-in puts the prompt after it aside`() = runTest(main) {
        destinations[REVIEW] = { REVIEW_SCREEN }
        notify.gate.value = NotifyGate.ASK
        signIn.value = signIn(SignInPhase.SignedOut())
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()
        viewModel.open(REVIEW)

        signIn.value = signIn(SignInPhase.SignedIn(SignInPhase.Access.UNLOCKED))
        testScheduler.advanceUntilIdle()

        assertEquals(RootScreen.Shell, viewModel.screen.value)
        assertEquals(ShellRoute.Review(2701), viewModel.uiState.value.stack.last())
    }

    @Test
    fun `a prompt with no route waiting stays until it is answered`() = runTest(main) {
        notify.gate.value = NotifyGate.ASK
        viewModel.follow(app, signIn, now, review, boards)
        testScheduler.advanceUntilIdle()

        assertEquals(emptyList<String>(), notify.calls)
        assertEquals(RootScreen.Notify, viewModel.screen.value)
    }

    /** The shell's sessions with the ones most tests do not look at. */
    private fun ShellViewModel.follow(
        app: StateFlow<AppUiState>,
        signIn: StateFlow<SignInUiState>,
        now: NowSession,
        review: ReviewSession,
        boards: BoardsSession,
        capture: CaptureSession = this@ShellViewModelTest.capture,
        agents: AgentsSession = this@ShellViewModelTest.agents
    ) = follow(app, signIn, now, review, boards, capture, agents, notify, settings)

    private companion object {
        const val LINK = "https://play.google.com/store/apps/details?id=com.stridelikeaboss.app"
        const val WEB_PAGE = "https://www.stridelikeaboss.com/boards/12?web=1"
        val REVIEW = Route.Review(taskId = 2701, boardId = 12)
        val REVIEW_SCREEN = RouteDestination.Screen(ShellRoute.Review(2701), Destination.REVIEW)
    }
}
