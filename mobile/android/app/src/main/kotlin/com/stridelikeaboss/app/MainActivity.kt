package com.stridelikeaboss.app

import android.content.ActivityNotFoundException
import android.content.Intent
import android.os.Bundle
import android.provider.Settings
import android.view.KeyboardShortcutGroup
import android.view.Menu
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.runtime.getValue
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.DEFAULT_ARGS_KEY
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import androidx.lifecycle.viewmodel.CreationExtras
import androidx.lifecycle.viewmodel.MutableCreationExtras
import com.stridelikeaboss.app.auth.WebFallback
import com.stridelikeaboss.app.push.NotifyModule
import com.stridelikeaboss.app.review.ActivityUnlocker
import com.stridelikeaboss.app.route.Route
import com.stridelikeaboss.app.route.RouteTable
import com.stridelikeaboss.app.route.isFromRecents
import com.stridelikeaboss.app.signin.SignInEffect
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.app.signin.StrideWeb
import com.stridelikeaboss.app.update.openStore
import com.stridelikeaboss.core.auth.ServerConfig
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.push.PushNotifier
import com.stridelikeaboss.core.push.RouteKeys
import com.stridelikeaboss.feature.agents.AgentsLiveMarker
import com.stridelikeaboss.feature.agents.AgentsNavigator
import com.stridelikeaboss.feature.agents.AgentsRoute
import com.stridelikeaboss.feature.agents.AgentsSessions
import com.stridelikeaboss.feature.agents.AgentsViewModel
import com.stridelikeaboss.feature.agents.GoalNavigator
import com.stridelikeaboss.feature.agents.GoalRoute
import com.stridelikeaboss.feature.agents.GoalViewModel
import com.stridelikeaboss.feature.agents.GoalsViewModel
import com.stridelikeaboss.feature.agents.TargetNavigator
import com.stridelikeaboss.feature.agents.TargetRoute
import com.stridelikeaboss.feature.agents.TargetViewModel
import com.stridelikeaboss.feature.agents.TargetWebAction
import com.stridelikeaboss.feature.agents.TargetsViewModel
import com.stridelikeaboss.feature.boards.BoardsRoute
import com.stridelikeaboss.feature.boards.BoardsViewModel
import com.stridelikeaboss.feature.boards.TaskDetailViewModel
import com.stridelikeaboss.feature.boards.TaskRoute
import com.stridelikeaboss.feature.boards.TaskTarget
import com.stridelikeaboss.feature.capture.CaptureRoute
import com.stridelikeaboss.feature.capture.CaptureViewModel
import com.stridelikeaboss.feature.now.NowDestination
import com.stridelikeaboss.feature.now.NowNavigator
import com.stridelikeaboss.feature.now.NowRoute
import com.stridelikeaboss.feature.now.NowViewModel
import com.stridelikeaboss.feature.review.DiffRoute
import com.stridelikeaboss.feature.review.DiffViewModel
import com.stridelikeaboss.feature.review.RequestChangesViewModel
import com.stridelikeaboss.feature.review.ReviewQueueRoute
import com.stridelikeaboss.feature.review.ReviewQueueViewModel
import com.stridelikeaboss.feature.review.ReviewRoute
import com.stridelikeaboss.feature.review.ReviewSessions
import com.stridelikeaboss.feature.review.ReviewViewModel
import com.stridelikeaboss.feature.review.ReviewWorkspaceNavigator
import com.stridelikeaboss.feature.review.ReviewWorkspaceRoute
import com.stridelikeaboss.feature.review.ReviewWorkspaceViewModel
import com.stridelikeaboss.feature.settings.SettingsNavigator
import com.stridelikeaboss.feature.settings.SettingsRoute
import com.stridelikeaboss.feature.settings.SettingsViewModel
import com.stridelikeaboss.feature.settings.notify.NotifyPromptRoute
import com.stridelikeaboss.feature.settings.notify.NotifyPromptViewModel
import dagger.hilt.android.AndroidEntryPoint
import javax.inject.Inject
import kotlinx.coroutines.launch

/**
 * The app's single activity: it shows the root screen the shell's view model
 * decides, opens the pages its view models ask for, and tells them when the
 * app comes to the front and leaves it. It is a FragmentActivity because the
 * approval's BiometricPrompt shows over one.
 */
@AndroidEntryPoint
internal class MainActivity : FragmentActivity() {
    @Inject
    lateinit var unlocker: ActivityUnlocker

    @Inject
    lateinit var server: ServerConfig

    @Inject
    lateinit var notifier: PushNotifier

    private val app: AppViewModel by viewModels()
    private val signIn: SignInViewModel by viewModels()
    private val shell: ShellViewModel by viewModels()
    private val now: NowViewModel by viewModels()
    private val review: ReviewQueueViewModel by viewModels()
    private val boards: BoardsViewModel by viewModels()
    private val reviewDetail: ReviewViewModel by viewModels()
    private val changes: RequestChangesViewModel by viewModels()
    private val diff: DiffViewModel by viewModels()
    private val workspace: ReviewWorkspaceViewModel by viewModels()
    private val task: TaskDetailViewModel by viewModels()
    private val capture: CaptureViewModel by viewModels()
    private val agents: AgentsViewModel by viewModels()
    private val targets: TargetsViewModel by viewModels()
    private val goals: GoalsViewModel by viewModels()
    private val target: TargetViewModel by viewModels()
    private val goal: GoalViewModel by viewModels()
    private val notify: NotifyPromptViewModel by viewModels()
    private val settings: SettingsViewModel by viewModels()
    private val agentsNavigator = object : AgentsNavigator {
        override fun openGoal(goalId: Int) = shell.pickGoal(goalId)

        override fun openTarget(targetId: Int) = shell.pickTarget(targetId)
    }
    internal val targetNavigator = object : TargetNavigator {
        override fun openGoal(goalId: Int) = shell.openGoal(goalId)

        override fun openOnWeb(targetId: Int) = openTargetOnWeb(targetId)

        override fun showGoals() = showAgentsGoals()
    }
    internal val goalNavigator = object : GoalNavigator {
        override fun openTask(taskId: Int, boardId: Int) = shell.openTask(TaskTarget(taskId, boardId = boardId))

        override fun openReview(taskId: Int) = shell.openReviewHere(taskId)

        override fun showGoals() = showAgentsGoals()
    }
    internal val reviewNavigator = object : ReviewWorkspaceNavigator {
        override fun pick(taskId: Int) = shell.pickReview(taskId)

        override fun next(taskId: Int) = shell.pickNextReview(taskId)

        override fun ended(taskId: Int) = shell.endReview(taskId)

        override fun showsFile(taskId: Int, index: Int?) = shell.showReviewFile(taskId, index)

        override fun seePlans() = openPricing()

        override fun openOnWeb(taskId: Int) = openReviewOnWeb(taskId)
    }
    internal val settingsNavigator = object : SettingsNavigator {
        override fun back() {
            shell.actions.back()
        }

        override fun openNotificationSettings() = start(
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
        )

        override fun openDevices() = start(WebFallback.customTab(this@MainActivity, StrideWeb(server).devices))

        override fun openPrivacyPolicy() =
            start(WebFallback.customTab(this@MainActivity, StrideWeb(server).privacyPolicy))

        override fun openDeleteAccount() =
            start(WebFallback.customTab(this@MainActivity, StrideWeb(server).deleteAccount))
    }
    internal val navigator = NowNavigator { destination ->
        when (destination) {
            is NowDestination.Review -> shell.openReview(destination.taskId)
            is NowDestination.Backlog -> shell.openBacklog(destination.boardId)
            is NowDestination.Web -> start(WebFallback.customTab(this, destination.url))
        }
    }

    /**
     * What a launch hands the view models' saved state: the debug build's stub
     * modes alone. Any app can start this activity, and an extra under a saved
     * name would set the shell's place or a draft; a route goes through [openRoute].
     */
    override val defaultViewModelCreationExtras: CreationExtras
        get() = MutableCreationExtras(super.defaultViewModelCreationExtras).also { extras ->
            extras[DEFAULT_ARGS_KEY] = Bundle().apply {
                putString(SignInViewModel.STUB_EXTRA, intent.getStringExtra(SignInViewModel.STUB_EXTRA))
                putString(NotifyModule.STUB_EXTRA, intent.getStringExtra(NotifyModule.STUB_EXTRA))
            }
        }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        unlocker.attach(this)
        enableEdgeToEdge()
        val agentsSessions = AgentsSessions(agents, targets, goals, target, goal)
        val reviews = ReviewSessions(review, changes, diff)
        shell.follow(app.uiState, signIn.uiState, now, reviews, boards, capture, agentsSessions, notify, settings)
        // An activity Android made again has its route already.
        if (savedInstanceState == null) openRoute(intent)
        val agentsScreens = ShellAgents(
            home = { AgentsRoute(agents, targets, goals, agentsNavigator) },
            marker = { AgentsLiveMarker(agents) },
            goal = { goalId -> GoalRoute(goal, goalId, goalNavigator) },
            target = { targetId -> TargetRoute(target, targetId, targetNavigator) },
            targetAction = { TargetWebAction(target) }
        )
        setContent {
            val screen by shell.screen.collectAsStateWithLifecycle()
            val signInState by signIn.uiState.collectAsStateWithLifecycle()
            val shellState by shell.uiState.collectAsStateWithLifecycle()
            StrideTheme {
                StrideApp(
                    screen = screen,
                    signIn = signInState,
                    signInActions = signIn,
                    shell = shellState,
                    shellActions = shell.actions,
                    onOpenStore = { link -> openStore(link) },
                    now = { NowRoute(now, navigator) },
                    review = { ReviewQueueRoute(review, onOpen = shell::pickReview) },
                    reviewWorkspace = { picked ->
                        ReviewWorkspaceRoute(
                            review,
                            reviewDetail,
                            changes,
                            diff,
                            workspace,
                            picked,
                            covered = shellState.coversReview,
                            navigator = reviewNavigator
                        )
                    },
                    boards = { BoardsRoute(boards, onOpenTask = shell::openTask) },
                    reviewDetail = { taskId ->
                        ReviewRoute(
                            reviewDetail,
                            changes,
                            diff,
                            review,
                            taskId,
                            covered = shellState.coversReview,
                            onOpenFile = shell::openReviewFile,
                            onNext = { shell.openNextReview(taskId) },
                            onShow = shell::showReview,
                            onSeePlans = ::openPricing,
                            onOpenOnWeb = ::openReviewOnWeb
                        )
                    },
                    reviewFile = { taskId, index ->
                        DiffRoute(
                            diff,
                            taskId,
                            index,
                            covered = shellState.coversReview,
                            onBack = { shell.actions.back() }
                        )
                    },
                    task = { target -> TaskRoute(task, target, onOpenOnWeb = ::openTaskOnWeb) },
                    newTask = { CaptureRoute(capture, onSaved = boards::start, onClose = shell.actions::closeSheet) },
                    agents = agentsScreens,
                    notify = { NotifyPromptRoute(notify) },
                    settings = { SettingsRoute(settings, settingsNavigator) }
                )
            }
        }
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) { signIn.effects.collect { effect -> run(effect) } }
        }
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) { shell.webPages.collect(::openWebPage) }
        }
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) { diff.title.collect(shell::showFileName) }
        }
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) { goal.title.collect(shell::showGoalTitle) }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        openRoute(intent)
    }

    /**
     * Opens what [intent]'s route keys name, as a widget row's or a
     * notification's do, or else the page of an App Link. A page for the web
     * needs no sign-in, so it opens at once.
     */
    private fun openRoute(intent: Intent) {
        if (intent.isFromRecents) return
        val keys = RouteKeys.of(intent::getStringExtra)
        keys?.let(notifier::dismiss)
        when (val route = keys?.let(RouteTable::route) ?: intent.dataString?.let(RouteTable::route)) {
            null -> Unit
            is Route.Web -> openWebPage(route.url)
            else -> shell.open(route)
        }
    }

    /** Lists the review's keys in the system's keyboard shortcuts helper, on every screen. */
    override fun onProvideKeyboardShortcuts(data: MutableList<KeyboardShortcutGroup>, menu: Menu?, deviceId: Int) {
        super.onProvideKeyboardShortcuts(data, menu, deviceId)
        data += reviewShortcutGroup(resources)
    }

    override fun onDestroy() {
        unlocker.detach(this)
        super.onDestroy()
    }

    override fun onStart() {
        super.onStart()
        signIn.onForeground()
        shell.onForeground()
    }

    override fun onStop() {
        // A stop for a new configuration, as when its window is resized beside
        // the browser, is not the app leaving the front.
        if (!isChangingConfigurations) {
            signIn.onBackground()
            shell.onBackground()
        }
        super.onStop()
    }

    private fun run(effect: SignInEffect) {
        when (effect) {
            is SignInEffect.OpenAuthorizePage -> signIn.onAuthorizePage(signIn.browser.open(this, effect.url))
            is SignInEffect.OpenWebPage -> openWebPage(effect.url)
        }
    }

    /** The Goals side of the Agents board, where a target or a goal that is gone sends the person. */
    private fun showAgentsGoals() {
        agents.selectGoals()
        shell.openAgents()
    }

    /** See plans: the web's Pricing page, in a Custom Tab. */
    private fun openPricing() {
        start(WebFallback.customTab(this, StrideWeb(server).pricing))
    }

    /** Approve on tablet or web: the web's Review page on [taskId], in a Custom Tab. */
    internal fun openReviewOnWeb(taskId: Int) {
        start(WebFallback.customTab(this, StrideWeb(server).review(taskId)))
    }

    /** The web's page of [taskId] on [boardId], in a Custom Tab, so the app's App Links never catch it. */
    internal fun openTaskOnWeb(boardId: Int, taskId: Int) {
        start(WebFallback.customTab(this, StrideWeb(server).task(boardId, taskId)))
    }

    /** The web's page of the target [targetId], in a Custom Tab, for a viewer as for its owner. */
    internal fun openTargetOnWeb(targetId: Int) {
        start(WebFallback.customTab(this, StrideWeb(server).target(targetId)))
    }

    /** In a named browser. */
    private fun openWebPage(url: String) {
        start(WebFallback.intent(this, url))
    }

    /** Starts [intent], when there is one; with nothing to open it the screen stays as it is. */
    private fun start(intent: Intent?) {
        if (intent == null) return
        try {
            startActivity(intent)
        } catch (_: ActivityNotFoundException) {
            // The browser went between the lookup and the start, or this Android has no such settings page.
        }
    }
}
