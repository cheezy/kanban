package com.stridelikeaboss.app.route

import com.stridelikeaboss.app.AppRouter
import com.stridelikeaboss.app.AppUiState
import com.stridelikeaboss.app.Destination
import com.stridelikeaboss.app.RecordingLive
import com.stridelikeaboss.app.RecordingNotify
import com.stridelikeaboss.app.RecordingSession
import com.stridelikeaboss.app.ShellRoute
import com.stridelikeaboss.app.ShellViewModel
import com.stridelikeaboss.app.signin.SignInPhase
import com.stridelikeaboss.app.signin.SignInUiState
import com.stridelikeaboss.core.auth.ApprovalUnlock
import com.stridelikeaboss.core.auth.ServerConfig
import com.stridelikeaboss.core.data.CachedInbox
import com.stridelikeaboss.core.data.Decision
import com.stridelikeaboss.core.data.DecisionCounts
import com.stridelikeaboss.core.data.DecisionDetail
import com.stridelikeaboss.core.data.DecisionError
import com.stridelikeaboss.core.data.DecisionInbox
import com.stridelikeaboss.core.data.DecisionLoad
import com.stridelikeaboss.core.data.DecisionSource
import com.stridelikeaboss.core.data.PageCheck
import com.stridelikeaboss.core.data.PageCheckSource
import com.stridelikeaboss.core.data.PageKind
import com.stridelikeaboss.core.network.ShellSummary
import com.stridelikeaboss.core.push.DecisionPush
import com.stridelikeaboss.core.push.RouteKeys
import com.stridelikeaboss.feature.boards.TaskTarget
import java.time.Instant
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import kotlinx.coroutines.withContext
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Test

/** Where a push, a widget row or an App Link leads after its check with the server (section 6.20 of the design). */
class RouteResolverTest {
    private val decisions = FakeDecisionList()
    private val pages = FakePages()
    private val resolver =
        RouteResolver({ decisions }, { pages }, ServerConfig.parse("https://www.stridelikeaboss.com", false))

    @After
    fun resetMain() {
        Dispatchers.resetMain()
    }

    @Test
    fun `each push event opens its screen`() = runTest {
        decisions.items = listOf(
            decision("released-1", DecisionDetail.Released(null)),
            decision("claim-1", DecisionDetail.ClaimExpired(null, null)),
            decision("hook-1", DecisionDetail.HookFailed(1, null))
        )
        val events = listOf(
            "review_requested",
            "task_unclaimed",
            "claim_expired",
            "after_goal_failed",
            "quiet_hours_summary",
            "task_reviewed",
            "goal_completed",
            "target_status_changed",
            "mentioned",
            "agent_waiting"
        )

        assertEquals(
            mapOf(
                "review_requested" to REVIEW,
                "task_unclaimed" to RouteDestination.Now("released-1"),
                "claim_expired" to RouteDestination.Now("claim-1"),
                "after_goal_failed" to RouteDestination.Now("hook-1"),
                "quiet_hours_summary" to RouteDestination.Now(),
                "task_reviewed" to task(TaskTarget(TASK, boardId = BOARD)),
                "goal_completed" to goal(TASK),
                "target_status_changed" to TARGET_SCREEN,
                "mentioned" to task(TaskTarget(TASK, boardId = BOARD, opensAtComments = true)),
                "agent_waiting" to RouteDestination.Agents
            ),
            events.associateWith { kind -> push(kind) }
        )
    }

    @Test
    fun `each web path in the table opens its screen`() = runTest {
        val paths = listOf(
            "/review",
            "/agents",
            "/boards/12",
            "/boards/12/goals/2684",
            "/boards/12/tasks/2701/edit",
            "/boards/12/tasks/2701/edit#comment-9",
            "/targets/31"
        )

        assertEquals(
            mapOf(
                "/review" to RouteDestination.Screen(null, Destination.REVIEW),
                "/agents" to RouteDestination.Agents,
                "/boards/12" to RouteDestination.Board(BOARD),
                "/boards/12/goals/2684" to goal(GOAL),
                "/boards/12/tasks/2701/edit" to REVIEW,
                "/boards/12/tasks/2701/edit#comment-9" to
                    task(TaskTarget(TASK, boardId = BOARD, opensAtComments = true)),
                "/targets/31" to TARGET_SCREEN
            ),
            paths.associateWith { path -> link(path) }
        )
    }

    @Test
    fun `other paths stay in the browser`() = runTest {
        val paths = listOf(
            "",
            "/",
            "/reviews",
            "/review/",
            "/review/2701",
            "/agents/",
            "/agents/7",
            "/boards",
            "/boards/",
            "/boards/new",
            "/boards/7/",
            "/boards//7",
            "/boards/7/settings",
            "/boards/7/edit",
            "/boards/7/archive",
            "/boards/7/goals",
            "/boards/7/goals/new",
            "/boards/7/goals/9/",
            "/boards/7/goals/9/edit",
            "/boards/7/tasks/9",
            "/boards/7/tasks/9/edit/",
            "/boards/7/tasks/9/clone",
            "/boards/7/columns/9/edit",
            "/boards/+7",
            "/boards/7a",
            "/boards/0",
            "/boards/7/tasks/new/edit",
            "/targets",
            "/targets/new",
            "/targets/archived",
            "/targets/7/edit",
            "/users/settings"
        )

        assertEquals(
            paths.associateWith { path -> RouteDestination.Web("$SITE$path?web=1") },
            paths.associateWith { path -> link(path) }
        )
        assertEquals(emptyList<Pair<PageKind, Int>>(), pages.asked)
    }

    @Test
    fun `a malformed extra falls back to Now`() = runTest {
        val ids = listOf("", " ", "abc", "-1", "0", "+7", "7a", "1.5", "99999999999", "\u0667")
        val kinds = listOf("review_requested", "task_reviewed", "goal_completed", "target_status_changed", "mentioned")
        val extras = kinds.flatMap { kind -> ids.map { id -> extras(kind, id) } } +
            listOf(mapOf("kind" to "drop_table"), mapOf("kind" to "review_requested"))

        assertEquals(emptyList<Any>(), extras.filter { keys -> push(keys) != RouteDestination.Now() })
        assertEquals(emptyList<Pair<PageKind, Int>>(), pages.asked)
    }

    @Test
    fun `the oauth callback outside sign-in opens on the web`() = runTest {
        assertEquals(
            RouteDestination.Web("$SITE/oauth/callback?code=EXAMPLE&state=xyz&web=1"),
            link("/oauth/callback?code=EXAMPLE&state=xyz")
        )
    }

    @Test
    fun `a web=1 link opens in the browser without looping`() = runTest {
        val paths = listOf(
            "/review?web=1",
            "/review?task=9&web=1",
            "/agents?web=1",
            "/boards/12?web=1",
            "/boards/12/goals/2684?web=1",
            "/boards/12/tasks/2701/edit?web=1",
            "/boards/12/tasks/2701/edit?web=1#comment-9",
            "/targets/31?web=1"
        )

        assertEquals(
            paths.associateWith { path -> RouteDestination.Web("$SITE$path") },
            paths.associateWith { path -> link(path) }
        )
    }

    @Test
    fun `a decided review opens the read-only task`() = runTest {
        pages.answers[PageKind.REVIEW] = PageCheck.GONE

        assertEquals(task(TaskTarget(TASK, boardId = BOARD)), link("/boards/12/tasks/2701/edit"))
        assertEquals(listOf(PageKind.REVIEW to TASK, PageKind.TASK to TASK), pages.asked)
    }

    @Test
    fun `a review 404 after a push opens Already decided`() = runTest {
        pages.answers[PageKind.REVIEW] = PageCheck.GONE

        assertEquals(task(TaskTarget(TASK, boardId = BOARD, reviewDecided = true)), push("review_requested"))
        assertEquals(listOf(PageKind.REVIEW to TASK), pages.asked)
    }

    @Test
    fun `a decided review whose task is gone too opens on the web after a link`() = runTest {
        pages.answers[PageKind.REVIEW] = PageCheck.GONE
        pages.answers[PageKind.TASK] = PageCheck.GONE

        assertEquals(TASK_ON_WEB, link("/boards/12/tasks/2701/edit"))
    }

    @Test
    fun `a review outside the plan opens on the web after a link and in the app after a push`() = runTest {
        pages.answers[PageKind.REVIEW] = PageCheck.FORBIDDEN

        assertEquals(TASK_ON_WEB, link("/boards/12/tasks/2701/edit"))
        assertEquals(REVIEW, push("review_requested"))
    }

    @Test
    fun `an archived task opens on the web after a link`() = runTest {
        pages.answers[PageKind.TASK] = PageCheck.ARCHIVED

        assertEquals(TASK_ON_WEB, link("/boards/12/tasks/2701/edit#comment-9"))
    }

    @Test
    fun `a decided review whose task is archived opens on the web after a link`() = runTest {
        pages.answers[PageKind.REVIEW] = PageCheck.GONE
        pages.answers[PageKind.TASK] = PageCheck.ARCHIVED

        assertEquals(TASK_ON_WEB, link("/boards/12/tasks/2701/edit"))
    }

    @Test
    fun `an archived task opens in the app after a push, whose screen says so`() = runTest {
        pages.answers[PageKind.TASK] = PageCheck.ARCHIVED

        assertEquals(task(TaskTarget(TASK, boardId = BOARD)), push("task_reviewed"))
        assertEquals(emptyList<Pair<PageKind, Int>>(), pages.asked)
    }

    @Test
    fun `a task that is gone or outside the plan opens on the web after a link`() = runTest {
        val answers = listOf(PageCheck.GONE, PageCheck.FORBIDDEN)

        assertEquals(
            answers.associateWith { TASK_ON_WEB },
            answers.associateWith { answer ->
                pages.answers[PageKind.TASK] = answer
                link("/boards/12/tasks/2701/edit#comment-9")
            }
        )
    }

    @Test
    fun `a goal that is gone or outside the plan opens on the web after a link`() = runTest {
        val answers = listOf(PageCheck.GONE, PageCheck.FORBIDDEN)

        assertEquals(
            answers.associateWith { RouteDestination.Web("$SITE/boards/12/goals/2684?web=1") },
            answers.associateWith { answer ->
                pages.answers[PageKind.GOAL] = answer
                link("/boards/12/goals/2684")
            }
        )
    }

    @Test
    fun `a completed goal opens unasked, since a push names no board to fall back to`() = runTest {
        pages.answers[PageKind.GOAL] = PageCheck.GONE

        assertEquals(goal(TASK), push("goal_completed"))
        assertEquals(emptyList<Pair<PageKind, Int>>(), pages.asked)
    }

    @Test
    fun `target links open Targets for non-owners`() = runTest {
        pages.answers[PageKind.TARGET] = PageCheck.GONE

        assertEquals(RouteDestination.Targets, link("/targets/31"))
        assertEquals(listOf(PageKind.TARGET to TARGET), pages.asked)
    }

    @Test
    fun `a target 404 opens Goals after a push and Targets after a link`() = runTest {
        pages.answers[PageKind.TARGET] = PageCheck.GONE

        assertEquals(RouteDestination.Goals, push("target_status_changed"))
        assertEquals(RouteDestination.Targets, link("/targets/31"))
    }

    @Test
    fun `a read-only viewer's target opens, as its owner's does`() = runTest {
        // The server answers 200 for both, and the check tells them no further apart.
        pages.answers[PageKind.TARGET] = PageCheck.OPEN

        assertEquals(TARGET_SCREEN, link("/targets/31"))
        assertEquals(TARGET_SCREEN, push("target_status_changed"))
    }

    @Test
    fun `a target outside the plan opens the target, whose screen says so`() = runTest {
        pages.answers[PageKind.TARGET] = PageCheck.FORBIDDEN

        assertEquals(TARGET_SCREEN, link("/targets/31"))
    }

    @Test
    fun `a board the person's list leaves out opens on the web`() = runTest {
        pages.answers[PageKind.BOARD] = PageCheck.GONE

        assertEquals(RouteDestination.Web("$SITE/boards/12?web=1"), link("/boards/12"))
        assertEquals(listOf(PageKind.BOARD to BOARD), pages.asked)
    }

    @Test
    fun `offline, a link opens its screen without the check`() = runTest {
        pages.offline()
        val paths = listOf(
            "/boards/12",
            "/boards/12/goals/2684",
            "/boards/12/tasks/2701/edit",
            "/boards/12/tasks/2701/edit#comment-9",
            "/targets/31"
        )

        assertEquals(
            mapOf(
                "/boards/12" to RouteDestination.Board(BOARD),
                "/boards/12/goals/2684" to goal(GOAL),
                "/boards/12/tasks/2701/edit" to REVIEW,
                "/boards/12/tasks/2701/edit#comment-9" to
                    task(TaskTarget(TASK, boardId = BOARD, opensAtComments = true)),
                "/targets/31" to TARGET_SCREEN
            ),
            paths.associateWith { path -> link(path) }
        )
    }

    @Test
    fun `offline, a push opens its screen without the check`() = runTest {
        pages.offline()

        assertEquals(REVIEW, push("review_requested"))
        assertEquals(TARGET_SCREEN, push("target_status_changed"))
    }

    @Test
    fun `a task that did not answer after its review was gone opens in the app`() = runTest {
        pages.answers[PageKind.REVIEW] = PageCheck.GONE
        pages.answers[PageKind.TASK] = PageCheck.UNANSWERED

        assertEquals(task(TaskTarget(TASK, boardId = BOARD)), link("/boards/12/tasks/2701/edit"))
    }

    @Test
    fun `a page on the web follows the server the build signs in to`() = runTest {
        pages.answers[PageKind.BOARD] = PageCheck.GONE
        val local = RouteResolver({ decisions }, { pages }, ServerConfig.parse("http://10.0.2.2:4000", true))

        assertEquals(RouteDestination.Web("http://10.0.2.2:4000/boards/12?web=1"), local.destination(Route.Board(12)))
    }

    @Test
    fun `a check that outlives sign-out opens nothing`() = runTest {
        val main = StandardTestDispatcher(testScheduler)
        Dispatchers.setMain(main)
        val answer = CompletableDeferred<PageCheck>()
        val slow = PageCheckSource { _, _ -> withContext(NonCancellable) { answer.await() } }
        val signIn = MutableStateFlow(signedIn())
        val shell = shell(RouteResolver({ decisions }, { slow }, ServerConfig.parse(SITE, false)), signIn)
        testScheduler.advanceUntilIdle()
        shell.open(Route.Review(TASK, BOARD))
        testScheduler.advanceUntilIdle()

        signIn.value = SignInUiState(SignInPhase.SignedOut(), ApprovalUnlock.DEVICE_CREDENTIAL)
        testScheduler.advanceUntilIdle()
        signIn.value = signedIn()
        testScheduler.advanceUntilIdle()
        answer.complete(PageCheck.OPEN)
        testScheduler.advanceUntilIdle()

        assertEquals(Destination.NOW, shell.uiState.value.selected)
        assertEquals(true, shell.uiState.value.atRoot)
    }

    @Test
    fun `a route to Now asks the server nothing`() = runTest {
        assertEquals(RouteDestination.Now(), resolver.destination(Route.Now()))
        assertEquals(0, decisions.loads)
    }

    @Test
    fun `a card of another kind for the same task is not the one asked for`() = runTest {
        decisions.items = listOf(decision("claim-1", DecisionDetail.ClaimExpired(null, null)))

        assertEquals(task(TaskTarget(TASK, boardId = BOARD)), push("task_unclaimed"))
    }

    @Test
    fun `a card of the same kind for another task is not the one asked for`() = runTest {
        decisions.items = listOf(decision("released-2", DecisionDetail.Released(null)).copy(taskId = TASK + 1))

        assertEquals(task(TaskTarget(TASK, boardId = BOARD)), push("task_unclaimed"))
    }

    @Test
    fun `an expired claim cleared meanwhile opens the task`() = runTest {
        assertEquals(task(TaskTarget(TASK, boardId = BOARD)), push("claim_expired"))
    }

    @Test
    fun `a goal hook cleared meanwhile opens the goal`() = runTest {
        assertEquals(goal(TASK), push("after_goal_failed"))
    }

    @Test
    fun `a cleared card with no board opens Now`() = runTest {
        assertEquals(
            RouteDestination.Now(),
            resolver.destination(Route.Now(NowCardRef(DecisionPush.RELEASED, TASK, boardId = null)))
        )
    }

    @Test
    fun `a list the server could not send opens Now at no card`() = runTest {
        decisions.answer = DecisionLoad.Failed(DecisionError.UNREACHABLE)

        assertEquals(RouteDestination.Now(), push("task_unclaimed"))
    }

    @Test
    fun `a check of the list says it was not shown, so it is not cached`() = runTest {
        push("task_unclaimed")

        assertEquals(listOf(false), decisions.shown)
    }

    /** Where a push of [kind] about the test's task, board and target leads. */
    private suspend fun push(kind: String): RouteDestination = push(
        mapOf(
            "kind" to kind,
            "task_id" to TASK.toString(),
            "board_id" to BOARD.toString(),
            "target_id" to TARGET.toString()
        )
    )

    private suspend fun push(extras: Map<String, String>): RouteDestination =
        resolver.destination(RouteTable.route(requireNotNull(RouteKeys.of(extras::get))))

    private suspend fun link(path: String): RouteDestination =
        resolver.destination(requireNotNull(RouteTable.route("$SITE$path")))

    private fun extras(kind: String, id: String) = mapOf(
        "kind" to kind,
        "task_id" to id,
        "board_id" to id,
        "target_id" to id
    )

    private fun shell(resolver: RouteResolver, signIn: MutableStateFlow<SignInUiState>): ShellViewModel {
        val shell = ShellViewModel(AppRouter { ShellSummary(name = null, waiting = 0) }, RecordingLive(), resolver)
        val session = RecordingSession()
        val app = MutableStateFlow<AppUiState>(AppUiState.UpToDate)
        shell.follow(app, signIn, session, session, session, session, session, RecordingNotify(), session)
        return shell
    }

    private fun signedIn() =
        SignInUiState(SignInPhase.SignedIn(SignInPhase.Access.UNLOCKED), ApprovalUnlock.DEVICE_CREDENTIAL)

    private fun task(target: TaskTarget) = RouteDestination.Screen(ShellRoute.Task(target), Destination.BOARDS)

    private fun goal(goalId: Int) = RouteDestination.Screen(ShellRoute.Goal(goalId), Destination.AGENTS)

    private fun decision(id: String, detail: DecisionDetail) = Decision(
        id = id,
        since = null,
        taskId = TASK,
        boardId = BOARD,
        boardName = "Stride Development",
        identifier = "W2701",
        title = null,
        priority = null,
        agent = null,
        holdsUp = null,
        actions = emptyList(),
        webUrl = null,
        detail = detail
    )

    private class FakeDecisionList : DecisionSource {
        var items = emptyList<Decision>()
        var answer: DecisionLoad = DecisionLoad.Loaded
        val shown = mutableListOf<Boolean>()
        var loads = 0

        override suspend fun load(show: (DecisionInbox, Instant) -> Boolean): DecisionLoad {
            loads += 1
            if (answer == DecisionLoad.Loaded) {
                shown += show(DecisionInbox(items, DecisionCounts(items.size, 0, 0)), Instant.EPOCH)
            }
            return answer
        }

        override suspend fun cached(): CachedInbox? = null

        override fun live(): Flow<DecisionInbox> = emptyFlow()

        override fun reconnects(): Flow<Unit> = emptyFlow()

        override fun online(): Flow<Boolean> = flowOf(true)
    }

    /** Answers a check as [answers] says, and OPEN for a kind it leaves out. */
    private class FakePages : PageCheckSource {
        val answers = mutableMapOf<PageKind, PageCheck>()
        val asked = mutableListOf<Pair<PageKind, Int>>()

        fun offline() {
            answers += PageKind.entries.associateWith { PageCheck.UNANSWERED }
        }

        override suspend fun check(kind: PageKind, id: Int): PageCheck {
            asked += kind to id
            return answers[kind] ?: PageCheck.OPEN
        }
    }

    private companion object {
        const val SITE = "https://www.stridelikeaboss.com"
        const val TASK = 2701
        const val BOARD = 12
        const val GOAL = 2684
        const val TARGET = 31
        val REVIEW = RouteDestination.Screen(ShellRoute.Review(TASK), Destination.REVIEW)
        val TARGET_SCREEN = RouteDestination.Screen(ShellRoute.Target(TARGET), Destination.AGENTS)
        val TASK_ON_WEB = RouteDestination.Web("$SITE/boards/12/tasks/2701/edit?web=1")
    }
}
