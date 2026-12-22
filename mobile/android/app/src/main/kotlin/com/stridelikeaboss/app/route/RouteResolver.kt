package com.stridelikeaboss.app.route

import com.stridelikeaboss.app.Destination
import com.stridelikeaboss.app.ShellRoute
import com.stridelikeaboss.app.signin.StrideWeb
import com.stridelikeaboss.core.auth.ServerConfig
import com.stridelikeaboss.core.data.Decision
import com.stridelikeaboss.core.data.DecisionLoad
import com.stridelikeaboss.core.data.DecisionSource
import com.stridelikeaboss.core.data.PageCheck
import com.stridelikeaboss.core.data.PageCheckSource
import com.stridelikeaboss.core.data.PageKind
import com.stridelikeaboss.core.data.kind
import com.stridelikeaboss.core.push.DecisionPush
import com.stridelikeaboss.feature.boards.TaskTarget
import dagger.Lazy
import javax.inject.Inject

/** Says where a route leads now; [RouteResolver] asks the server, and tests pass a fake. */
internal fun interface RouteCheck {
    suspend fun destination(route: Route): RouteDestination
}

/**
 * Checks a route with the server, since a tap can come long after the push,
 * the widget or the link it was on: what it was about may be decided, archived
 * or gone by now. A check with no answer, as offline, still opens the screen,
 * which says itself what is wrong.
 */
internal class RouteResolver @Inject constructor(
    private val decisions: Lazy<DecisionSource>,
    private val pages: Lazy<PageCheckSource>,
    server: ServerConfig
) : RouteCheck {
    private val web = StrideWeb(server)

    override suspend fun destination(route: Route): RouteDestination = when (route) {
        is Route.Now -> route.card?.let { card -> card(card) } ?: RouteDestination.Now()
        is Route.Review -> review(route)
        is Route.Task -> task(route)
        is Route.Goal -> goal(route)
        is Route.Target -> target(route)
        is Route.Board -> board(route)
        Route.ReviewQueue -> RouteDestination.Screen(null, Destination.REVIEW)
        Route.Agents -> RouteDestination.Screen(null, Destination.AGENTS)
        is Route.Web -> RouteDestination.Web(route.url)
    }

    /**
     * The review while it waits. One that is gone opens the task: already
     * decided after a push, and as any other link to the task does after a link.
     */
    private suspend fun review(route: Route.Review): RouteDestination {
        val link = route.from == RouteSource.LINK
        val answer = check(PageKind.REVIEW, route.taskId)
        return when {
            answer == PageCheck.GONE && link -> task(Route.Task(route.taskId, route.boardId, route.from))

            answer == PageCheck.GONE ->
                taskScreen(TaskTarget(route.taskId, boardId = route.boardId, reviewDecided = true))

            answer == PageCheck.FORBIDDEN && link -> RouteDestination.Web(web.task(route.boardId, route.taskId))

            else -> RouteDestination.Screen(ShellRoute.Review(route.taskId), Destination.REVIEW)
        }
    }

    /** A push's task opens unasked, since its screen says itself when it is gone; a link's then stays on the web. */
    private suspend fun task(route: Route.Task): RouteDestination {
        val opens = route.from == RouteSource.PUSH || check(PageKind.TASK, route.taskId).opens
        return if (opens) {
            taskScreen(TaskTarget(route.taskId, boardId = route.boardId, opensAtComments = route.atComments))
        } else {
            RouteDestination.Web(web.task(route.boardId, route.taskId))
        }
    }

    /** A push names no board to open on the web, so its goal opens unasked and says itself when it is gone. */
    private suspend fun goal(route: Route.Goal): RouteDestination = when {
        route.boardId == null || check(PageKind.GOAL, route.goalId).opens ->
            RouteDestination.Screen(ShellRoute.Goal(route.goalId), Destination.AGENTS)

        else -> RouteDestination.Web(web.goal(route.boardId, route.goalId))
    }

    /** The target for its owner or a read-only viewer; for anyone else Goals after a push and Targets after a link. */
    private suspend fun target(route: Route.Target): RouteDestination = when {
        check(PageKind.TARGET, route.targetId) != PageCheck.GONE ->
            RouteDestination.Screen(ShellRoute.Target(route.targetId), Destination.AGENTS)

        route.from == RouteSource.PUSH -> RouteDestination.Goals

        else -> RouteDestination.Targets
    }

    private suspend fun board(route: Route.Board): RouteDestination =
        if (check(PageKind.BOARD, route.boardId) == PageCheck.GONE) {
            RouteDestination.Web(web.board(route.boardId))
        } else {
            RouteDestination.Board(route.boardId)
        }

    private suspend fun check(kind: PageKind, id: Int): PageCheck = pages.get().check(kind, id)

    private val PageCheck.opens: Boolean get() = this == PageCheck.OPEN || this == PageCheck.UNANSWERED

    /** Now at the card while it waits, else what the card was about, or Now when the list did not come. */
    private suspend fun card(card: NowCardRef): RouteDestination {
        var waiting: List<Decision>? = null
        val load = decisions.get().load { inbox, _ ->
            waiting = inbox.items
            false
        }
        val items = waiting.takeIf { load == DecisionLoad.Loaded } ?: return RouteDestination.Now()
        val shown = items.find { item -> item.taskId == card.taskId && item.detail.kind == card.decision.decision }
        return if (shown == null) cleared(card) else RouteDestination.Now(shown.id)
    }

    private fun cleared(card: NowCardRef): RouteDestination = when {
        card.decision == DecisionPush.HOOK_FAILED ->
            RouteDestination.Screen(ShellRoute.Goal(card.taskId), Destination.AGENTS)

        card.boardId == null -> RouteDestination.Now()

        else -> taskScreen(TaskTarget(card.taskId, boardId = card.boardId))
    }

    private fun taskScreen(target: TaskTarget) = RouteDestination.Screen(ShellRoute.Task(target), Destination.BOARDS)
}
