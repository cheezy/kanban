package com.stridelikeaboss.app.route

import com.stridelikeaboss.app.Destination
import com.stridelikeaboss.app.ShellRoute
import com.stridelikeaboss.core.push.DecisionPush
import com.stridelikeaboss.core.push.RouteKeys

/** What a tap from outside the app asks for, before the server says whether it still applies. */
internal sealed interface Route {
    /** Now, at [card] when the tap names one. */
    data class Now(val card: NowCardRef? = null) : Route

    /** The review of [taskId] on the board [boardId]. */
    data class Review(val taskId: Int, val boardId: Int) : Route
}

/** A card on Now by what it is about: [taskId] is the goal's id for a failed goal hook. */
internal data class NowCardRef(val decision: DecisionPush, val taskId: Int, val boardId: Int?)

/** Where the shell goes for a route, once it is checked. */
internal sealed interface RouteDestination {
    /** Now's first screen, at the card with the id [cardId] when there is one. */
    data class Now(val cardId: String? = null) : RouteDestination

    /** [route] over the first screen of [on]. */
    data class Screen(val route: ShellRoute, val on: Destination) : RouteDestination
}

/**
 * The route table: which route a push's keys ask for, a widget row's too,
 * which carries the same keys. Anything it cannot read opens Now.
 */
internal object RouteTable {
    fun route(keys: RouteKeys): Route {
        val taskId = keys.taskId ?: return Route.Now()
        val boardId = keys.boardId
        return when (val decision = DecisionPush.ofPush(keys.kind)) {
            null -> Route.Now()

            DecisionPush.REVIEW -> if (boardId == null) Route.Now() else Route.Review(taskId, boardId)

            DecisionPush.RELEASED, DecisionPush.CLAIM_EXPIRED, DecisionPush.HOOK_FAILED ->
                Route.Now(NowCardRef(decision, taskId, boardId))
        }
    }
}
