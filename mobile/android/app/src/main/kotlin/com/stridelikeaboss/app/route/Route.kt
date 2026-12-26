package com.stridelikeaboss.app.route

import com.stridelikeaboss.app.Destination
import com.stridelikeaboss.app.ShellRoute
import com.stridelikeaboss.core.push.DecisionPush

/** Where a route came from, which decides what opens when its page is gone. */
internal enum class RouteSource {
    /** A notification, or a widget row, which carries the same keys. */
    PUSH,

    /** An App Link to a web page. */
    LINK
}

/** What a tap from outside the app asks for, before the server says whether it still applies. */
internal sealed interface Route {
    /** Now, at [card] when the tap names one. */
    data class Now(val card: NowCardRef? = null) : Route

    /** The review of [taskId] on the board [boardId]. */
    data class Review(val taskId: Int, val boardId: Int, val from: RouteSource = RouteSource.PUSH) : Route

    /** The task [taskId] on the board [boardId], at its comments when a mention led here. */
    data class Task(val taskId: Int, val boardId: Int, val from: RouteSource, val atComments: Boolean = false) : Route

    /** The goal [goalId]; only a link names its board. */
    data class Goal(val goalId: Int, val boardId: Int? = null) : Route

    data class Target(val targetId: Int, val from: RouteSource) : Route

    data class Board(val boardId: Int) : Route

    data object ReviewQueue : Route

    data object Agents : Route

    /** A Stride page the app has no screen for, marked `web=1` so it stays in the browser. */
    data class Web(val url: String) : Route
}

/** A card on Now by what it is about: [taskId] is the goal's id for a failed goal hook. */
internal data class NowCardRef(val decision: DecisionPush, val taskId: Int, val boardId: Int?)

/** Where the shell goes for a route, once it is checked. */
internal sealed interface RouteDestination {
    /** Now's first screen, at the card with the id [cardId] when there is one. */
    data class Now(val cardId: String? = null) : RouteDestination

    /** [route] over the first screen of [on], or that first screen alone. */
    data class Screen(val route: ShellRoute?, val on: Destination) : RouteDestination

    /** The Boards screen, on the board [boardId]. */
    data class Board(val boardId: Int) : RouteDestination

    /** The Agents side of the Agents board. */
    data object Agents : RouteDestination

    /** The Goals side of the Agents board. */
    data object Goals : RouteDestination

    /** The Targets side of the Agents board. */
    data object Targets : RouteDestination

    /** A web page, in the browser and over the screen that shows. */
    data class Web(val url: String) : RouteDestination
}
