package com.stridelikeaboss.app

import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.stridelikeaboss.app.route.Route
import com.stridelikeaboss.app.route.RouteCheck
import com.stridelikeaboss.app.route.RouteDestination
import com.stridelikeaboss.app.route.RouteResolver
import com.stridelikeaboss.app.signin.SignInUiState
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.core.network.ShellSummarySource
import com.stridelikeaboss.core.network.live.LiveLifecycle
import com.stridelikeaboss.feature.agents.AgentsSession
import com.stridelikeaboss.feature.agents.GoalTitle
import com.stridelikeaboss.feature.boards.BoardsSession
import com.stridelikeaboss.feature.boards.TaskTarget
import com.stridelikeaboss.feature.capture.CaptureSession
import com.stridelikeaboss.feature.now.NowSession
import com.stridelikeaboss.feature.review.ReviewFile
import com.stridelikeaboss.feature.review.ReviewSession
import com.stridelikeaboss.feature.settings.SettingsSession
import com.stridelikeaboss.feature.settings.notify.NotifySession
import dagger.hilt.android.lifecycle.HiltViewModel
import java.util.Optional
import javax.inject.Inject
import javax.inject.Provider
import kotlin.jvm.optionals.getOrNull
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.dropWhile
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.launch

/**
 * Holds the app root's screen and the shell's [AppRouter] for the activity,
 * so the back stacks and an open sheet outlive a new configuration: a
 * rotation, a fold or a window resized beside another app. The activity's
 * saved state keeps them through the app's process ending. The live channel
 * runs only while the shell shows in front: a sign-out forgets its last
 * states, and any other screen or a trip to the background stops it.
 */
@HiltViewModel
internal class ShellViewModel(
    private val router: AppRouter,
    private val live: LiveLifecycle,
    private val check: RouteCheck
) : ViewModel() {
    @Inject
    constructor(
        app: Provider<ShellSummarySource>,
        stub: Optional<StubShellSource>,
        launch: SavedStateHandle,
        live: LiveLifecycle,
        resolver: RouteResolver
    ) : this(
        AppRouter(launch, stub.getOrNull()?.summary(launch.get<String>(SignInViewModel.STUB_EXTRA)) ?: app.get()),
        live,
        resolver
    )

    private val root = MutableStateFlow<RootScreen>(RootScreen.Blank)
    private var following: Job? = null
    private var pending: Route? = null
    private var opening: Job? = null
    private var now: NowSession? = null
    private var review: ReviewSession? = null
    private var boards: BoardsSession? = null
    private var agents: AgentsSession? = null
    private var capture: CaptureSession? = null
    private var notify: NotifySession? = null
    private var settings: SettingsSession? = null
    private var away = false
    private val web = Channel<String>(Channel.BUFFERED)

    /** The Stride pages a route leads to that the app does not show, once each, for the browser. */
    val webPages: Flow<String> = web.receiveAsFlow()

    /** What fills the app's window, as [RootScreen.of] decides it. */
    val screen: StateFlow<RootScreen> = root.asStateFlow()

    val uiState: StateFlow<ShellState> = router.uiState

    val actions: ShellActions = router

    /**
     * Decides the root's screen from [app], [signIn] and [notify] for as long as this
     * view model lives, in the background too, so a sign-out clears the shell
     * with the destinations' sessions while the app is away. Only the first
     * call starts it: a new activity after a new configuration finds it running.
     */
    fun follow(
        app: StateFlow<AppUiState>,
        signIn: StateFlow<SignInUiState>,
        now: NowSession,
        review: ReviewSession,
        boards: BoardsSession,
        capture: CaptureSession,
        agents: AgentsSession,
        notify: NotifySession,
        settings: SettingsSession
    ) {
        if (following != null) return
        this.now = now
        this.review = review
        this.boards = boards
        this.capture = capture
        this.agents = agents
        this.notify = notify
        this.settings = settings
        root.value = RootScreen.of(app.value, signIn.value.phase, notify.gate.value)
        following = viewModelScope.launch {
            combine(app, signIn, notify.gate) { update, person, gate -> RootScreen.of(update, person.phase, gate) }
                .distinctUntilChanged()
                .collect(::show)
        }
        viewModelScope.launch {
            // The shell starts with Settings closed, and there is nothing to close until it opened once.
            uiState.map { shell -> shell.settingsOpen }.distinctUntilChanged().dropWhile { open -> !open }
                .collect { open -> if (open) settings.start() else settings.close() }
        }
    }

    /**
     * Notes that the app left the front, so the next return loads the summary
     * again, and stops the live channel.
     */
    fun onBackground() {
        away = true
        live.stop()
    }

    /**
     * Loads the summary, Now, the Review queue and an open Settings again,
     * sends a push token the server lacks and resumes the live channel when the
     * app comes back to the front with the shell showing; the start a new
     * configuration brings is no return.
     */
    fun onForeground() {
        if (away && router.showsShell) {
            refresh()
            if (uiState.value.settingsOpen) settings?.start()
            live.resume()
        }
        away = false
    }

    /**
     * Opens [route] once the shell shows, so one that came with a launch or
     * at Sign in opens after it, and one at the notifications prompt puts the
     * prompt aside. Only the latest opens, and a sign-out drops the one being checked.
     */
    fun open(route: Route) {
        pending = route
        if (router.showsShell) openPending()
        if (root.value == RootScreen.Notify) notify?.putAside()
    }

    private fun openPending() {
        val route = pending ?: return
        pending = null
        opening?.cancel()
        opening = viewModelScope.launch {
            val destination = check.destination(route)
            // A check can answer after its cancel, as after a sign-out, and must then open nothing.
            ensureActive()
            go(destination)
        }
    }

    private fun go(destination: RouteDestination) {
        when (destination) {
            is RouteDestination.Now -> {
                router.open(null, Destination.NOW)
                now?.focus(destination.cardId)
            }

            is RouteDestination.Screen -> router.open(destination.route, destination.on)

            is RouteDestination.Board -> {
                router.openBoards()
                boards?.openBoard(destination.boardId)
            }

            RouteDestination.Agents -> {
                agents?.selectAgents()
                router.openAgents()
            }

            RouteDestination.Goals -> {
                agents?.selectGoals()
                router.openAgents()
            }

            RouteDestination.Targets -> {
                agents?.selectTargets()
                router.openAgents()
            }

            is RouteDestination.Web -> web.trySend(destination.url)
        }
    }

    private fun show(screen: RootScreen) {
        root.value = screen
        if (screen != RootScreen.Shell) opening?.cancel()
        if (screen == RootScreen.Notify && pending != null) notify?.putAside()
        when {
            router.follow(screen) -> {
                refresh()
                if (!away) live.resume()
                openPending()
            }

            screen == RootScreen.SignIn -> {
                forgetWebPages()
                live.forget()
                now?.forget()
                review?.forget()
                boards?.forget()
                agents?.forget()
                capture?.forget()
                notify?.forget()
                settings?.forget()
            }

            screen != RootScreen.Shell -> live.stop()
        }
    }

    /** A page asked for while the app was away belongs to the person who left. */
    private fun forgetWebPages() {
        while (web.tryReceive().isSuccess) continue
    }

    private fun refresh() {
        viewModelScope.launch { router.refresh() }
        now?.start()
        review?.start()
        boards?.start()
        agents?.start()
        notify?.start()
    }

    /** Shows the goal [goalId], picked on the Agents board. */
    fun pickGoal(goalId: Int) {
        router.pickGoal(goalId)
    }

    /** Shows the target [targetId], picked on the Agents board. */
    fun pickTarget(targetId: Int) {
        router.pickTarget(targetId)
    }

    /** Opens the goal [goalId] over the screen that shows. */
    fun openGoal(goalId: Int) {
        router.openGoal(goalId)
    }

    /** Leaves a target or a goal for the Agents board, which its view model has put on its Goals side. */
    fun openAgents() {
        router.openAgents()
    }

    /** Opens the review of [taskId] over Now. */
    fun openReview(taskId: Int) {
        router.openReview(taskId)
    }

    /** Opens the review of [taskId] over the screen that shows. */
    fun openReviewHere(taskId: Int) {
        router.openReviewHere(taskId)
    }

    /** The Approved toast's Next after [taskId]: the next review the queue holds, else back to where the review opened. */
    fun openNextReview(taskId: Int) {
        router.nextReview(review?.nextAfter(taskId))
    }

    /** Shows the review of [taskId], J's or K's, in place of the review on top. */
    fun showReview(taskId: Int) {
        router.nextReview(taskId)
    }

    /** Shows the review of [taskId], picked in the Review queue. */
    fun pickReview(taskId: Int) {
        router.pickReview(taskId)
    }

    /** Lays file [index], shown in the workspace, over the review of [taskId], for a window folded to one column. */
    fun showReviewFile(taskId: Int, index: Int?) {
        router.showReviewFile(taskId, index)
    }

    /** The workspace's Next after [taskId]: the next review the queue holds, else the queue alone. */
    fun pickNextReview(taskId: Int) {
        router.pickNextReview(taskId, review?.nextAfter(taskId))
    }

    /** The decided review of [taskId] was left in the workspace: coming back to it would find nothing. */
    fun endReview(taskId: Int) {
        router.pickNextReview(taskId, next = null)
    }

    /** Opens [file] of a review over the review. */
    fun openReviewFile(file: ReviewFile) {
        router.openReviewFile(file.taskId, file.index)
    }

    /** Opens the task [target] names over the screen that shows. */
    fun openTask(target: TaskTarget) {
        router.openTask(target)
    }

    /** Titles the top bar with [name] while a review's file is on top. */
    fun showFileName(name: String?) {
        router.showFileName(name)
    }

    /** Titles the top bar with [title]'s identifier while its goal is on top. */
    fun showGoalTitle(title: GoalTitle?) {
        router.showGoalTitle(title)
    }

    /** Opens [boardId] on the Boards destination, on its Backlog column. */
    fun openBacklog(boardId: Int) {
        router.openBoards()
        boards?.openBacklog(boardId)
    }
}
