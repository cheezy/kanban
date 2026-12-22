package com.stridelikeaboss.app.route

import com.stridelikeaboss.app.Destination
import com.stridelikeaboss.app.ShellRoute
import com.stridelikeaboss.core.data.Decision
import com.stridelikeaboss.core.data.DecisionLoad
import com.stridelikeaboss.core.data.DecisionSource
import com.stridelikeaboss.core.data.ReviewLoad
import com.stridelikeaboss.core.data.ReviewSource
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
 * Checks a route with the server, since a tap can come long after the push or
 * the widget it was on: what it was about may be decided or claimed by now.
 * The check caches nothing, and one that fails still opens the screen, which
 * says itself what is wrong.
 */
internal class RouteResolver @Inject constructor(
    private val decisions: Lazy<DecisionSource>,
    private val reviews: Lazy<ReviewSource>
) : RouteCheck {
    override suspend fun destination(route: Route): RouteDestination = when (route) {
        is Route.Now -> route.card?.let { card -> card(card) } ?: RouteDestination.Now()
        is Route.Review -> review(route)
    }

    /** The review, or the task read-only when the review was decided meanwhile. */
    private suspend fun review(route: Route.Review): RouteDestination =
        when (reviews.get().load(route.taskId) { _, _ -> false }) {
            ReviewLoad.Gone -> task(TaskTarget(route.taskId, boardId = route.boardId, reviewDecided = true))

            ReviewLoad.Loaded, is ReviewLoad.Failed ->
                RouteDestination.Screen(ShellRoute.Review(route.taskId), Destination.REVIEW)
        }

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

        else -> task(TaskTarget(card.taskId, boardId = card.boardId))
    }

    private fun task(target: TaskTarget) = RouteDestination.Screen(ShellRoute.Task(target), Destination.BOARDS)
}
