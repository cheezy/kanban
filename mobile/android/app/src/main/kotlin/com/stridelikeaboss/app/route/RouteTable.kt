package com.stridelikeaboss.app.route

import com.stridelikeaboss.core.auth.OnWeb
import com.stridelikeaboss.core.auth.ServerConfig
import com.stridelikeaboss.core.push.DecisionPush
import com.stridelikeaboss.core.push.NotificationKind
import com.stridelikeaboss.core.push.RouteKeys
import java.net.URI

/**
 * The route table of the design's section 6.20: which route a push's keys, a
 * widget row's or an App Link's page ask for. Any of them can be another
 * app's to make up, so an id is read strictly and a route only opens a screen.
 */
internal object RouteTable {
    /** The one site whose App Links Android gives this app, whichever server a debug build signs in to. */
    val SITE: ServerConfig = ServerConfig.parse("https://www.stridelikeaboss.com", debugBuild = false)

    private const val COMMENT = "comment-"
    private const val ID = "([1-9][0-9]*)"
    private val BOARD = Regex("/boards/$ID")
    private val GOAL = Regex("/boards/$ID/goals/$ID")
    private val TASK = Regex("/boards/$ID/tasks/$ID/edit")
    private val TARGET = Regex("/targets/$ID")

    /** The route [keys] ask for; keys that lack what their kind needs, or name no kind known here, open Now. */
    fun route(keys: RouteKeys): Route = when (NotificationKind.ofPush(keys.kind)) {
        NotificationKind.REVIEW_REQUESTED ->
            task(keys) { taskId, boardId -> Route.Review(taskId, boardId, RouteSource.PUSH) }

        NotificationKind.TASK_UNCLAIMED -> card(DecisionPush.RELEASED, keys)

        NotificationKind.CLAIM_EXPIRED -> card(DecisionPush.CLAIM_EXPIRED, keys)

        NotificationKind.AFTER_GOAL_FAILED -> card(DecisionPush.HOOK_FAILED, keys)

        NotificationKind.TASK_REVIEWED ->
            task(keys) { taskId, boardId -> Route.Task(taskId, boardId, RouteSource.PUSH) }

        NotificationKind.MENTIONED ->
            task(keys) { taskId, boardId -> Route.Task(taskId, boardId, RouteSource.PUSH, atComments = true) }

        // The push names the goal by the task id, as a failed goal hook's does.
        NotificationKind.GOAL_COMPLETED -> keys.taskId?.let { goalId -> Route.Goal(goalId) } ?: Route.Now()

        NotificationKind.TARGET_STATUS_CHANGED ->
            keys.targetId?.let { targetId -> Route.Target(targetId, RouteSource.PUSH) } ?: Route.Now()

        // The app has no screen for one agent.
        NotificationKind.AGENT_WAITING -> Route.Agents

        NotificationKind.QUIET_HOURS_SUMMARY, null -> Route.Now()
    }

    /**
     * The route the web page [link] asks for, or null when it is no page of
     * [SITE], which names nothing here. A page with no screen in the app, or
     * one the app itself sent to the web, stays on the web.
     */
    fun route(link: String): Route? {
        val marked = OnWeb.mark(link, SITE) ?: return null
        val screen = if (marked == link) null else screen(URI(link))
        return screen ?: Route.Web(marked)
    }

    /** The whole path has to match, so a trailing slash or a doubled one is no screen's page. */
    private fun screen(page: URI): Route? = when (val path = page.rawPath) {
        "/review" -> Route.ReviewQueue

        "/agents" -> Route.Agents

        else ->
            BOARD.ids(path)?.let { (board) -> Route.Board(board) }
                ?: TARGET.ids(path)?.let { (target) -> Route.Target(target, RouteSource.LINK) }
                ?: GOAL.ids(path)?.let { (board, goal) -> Route.Goal(goal, board) }
                ?: TASK.ids(path)?.let { (board, task) -> taskPage(task, board, page.rawFragment) }
    }

    /** A mention links to a comment, which opens the task there; any other link to a task opens its review. */
    private fun taskPage(taskId: Int, boardId: Int, fragment: String?): Route =
        if (fragment?.startsWith(COMMENT) == true) {
            Route.Task(taskId, boardId, RouteSource.LINK, atComments = true)
        } else {
            Route.Review(taskId, boardId, RouteSource.LINK)
        }

    private fun task(keys: RouteKeys, open: (taskId: Int, boardId: Int) -> Route): Route {
        val taskId = keys.taskId ?: return Route.Now()
        val boardId = keys.boardId ?: return Route.Now()
        return open(taskId, boardId)
    }

    private fun card(decision: DecisionPush, keys: RouteKeys): Route =
        Route.Now(keys.taskId?.let { taskId -> NowCardRef(decision, taskId, keys.boardId) })

    /** The ids in [path], or null when it is another page or one is too large to be an id. */
    private fun Regex.ids(path: String): List<Int>? {
        val ids = matchEntire(path)?.groupValues?.drop(1) ?: return null
        return ids.map { id -> id.toIntOrNull() ?: return null }
    }
}
