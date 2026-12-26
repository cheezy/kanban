package com.stridelikeaboss.app.route

import com.stridelikeaboss.core.push.DecisionPush
import com.stridelikeaboss.core.push.RouteKeys
import org.junit.Assert.assertEquals
import org.junit.Test

/** Which route a push's keys, a widget row's or an App Link's page ask for (section 6.20 of the design). */
class RouteTableTest {
    @Test
    fun `a requested review opens the review`() {
        assertEquals(
            Route.Review(2701, 12, RouteSource.PUSH),
            RouteTable.route(RouteKeys("review_requested", 2701, 12))
        )
    }

    @Test
    fun `a released task opens its card on Now`() {
        assertEquals(card(DecisionPush.RELEASED, 12), RouteTable.route(RouteKeys("task_unclaimed", 2701, 12)))
    }

    @Test
    fun `an expired claim opens its card on Now`() {
        assertEquals(card(DecisionPush.CLAIM_EXPIRED, 12), RouteTable.route(RouteKeys("claim_expired", 2701, 12)))
    }

    @Test
    fun `a failed goal hook opens the goal's card on Now`() {
        assertEquals(card(DecisionPush.HOOK_FAILED, 12), RouteTable.route(RouteKeys("after_goal_failed", 2701, 12)))
    }

    @Test
    fun `a task reviewed by someone else opens the task`() {
        assertEquals(
            Route.Task(2701, 12, RouteSource.PUSH),
            RouteTable.route(RouteKeys("task_reviewed", 2701, 12))
        )
    }

    @Test
    fun `a mention opens the task at its comments`() {
        assertEquals(
            Route.Task(2701, 12, RouteSource.PUSH, atComments = true),
            RouteTable.route(RouteKeys("mentioned", 2701, 12, commentId = 9))
        )
    }

    @Test
    fun `a completed goal opens the goal the task id names`() {
        assertEquals(Route.Goal(2684), RouteTable.route(RouteKeys("goal_completed", 2684, 12)))
    }

    @Test
    fun `a target's new status opens the target`() {
        assertEquals(
            Route.Target(31, RouteSource.PUSH),
            RouteTable.route(RouteKeys("target_status_changed", null, null, targetId = 31))
        )
    }

    @Test
    fun `a waiting agent opens the Agents tab`() {
        assertEquals(Route.Agents, RouteTable.route(RouteKeys("agent_waiting", 2701, 12)))
    }

    @Test
    fun `the quiet hours summary opens Now`() {
        assertEquals(Route.Now(), RouteTable.route(RouteKeys("quiet_hours_summary", 2701, 12)))
    }

    @Test
    fun `a card without its board still opens on Now`() {
        assertEquals(card(DecisionPush.RELEASED, null), RouteTable.route(RouteKeys("task_unclaimed", 2701, null)))
    }

    @Test
    fun `a review without its board opens Now`() {
        assertEquals(Route.Now(), RouteTable.route(RouteKeys("review_requested", 2701, null)))
    }

    @Test
    fun `a review without its task opens Now`() {
        assertEquals(Route.Now(), RouteTable.route(RouteKeys("review_requested", null, 12)))
    }

    @Test
    fun `a card without its task opens Now`() {
        assertEquals(Route.Now(), RouteTable.route(RouteKeys("claim_expired", null, 12)))
    }

    @Test
    fun `a reviewed task without its board opens Now`() {
        assertEquals(Route.Now(), RouteTable.route(RouteKeys("task_reviewed", 2701, null)))
    }

    @Test
    fun `a mention without its task opens Now`() {
        assertEquals(Route.Now(), RouteTable.route(RouteKeys("mentioned", null, 12, commentId = 9)))
    }

    @Test
    fun `a goal without its id opens Now`() {
        assertEquals(Route.Now(), RouteTable.route(RouteKeys("goal_completed", null, 12)))
    }

    @Test
    fun `a target without its id opens Now, whatever task comes with it`() {
        assertEquals(Route.Now(), RouteTable.route(RouteKeys("target_status_changed", 2701, 12)))
    }

    @Test
    fun `a kind this app does not know opens Now`() {
        assertEquals(Route.Now(), RouteTable.route(RouteKeys("now", 2701, 12)))
    }

    @Test
    fun `a link's comment fragment opens the task at its comments`() {
        assertEquals(
            Route.Task(2701, 12, RouteSource.LINK, atComments = true),
            RouteTable.route("$SITE/boards/12/tasks/2701/edit#comment-9")
        )
    }

    @Test
    fun `a comment fragment with a query before it still opens the task at its comments`() {
        assertEquals(
            Route.Task(2701, 12, RouteSource.LINK, atComments = true),
            RouteTable.route("$SITE/boards/12/tasks/2701/edit?tab=comments#comment-9")
        )
    }

    @Test
    fun `a fragment that names no comment opens the review`() {
        val links = listOf("#", "#comments", "#top", "#Comment-9", "#x-comment-9").map { hash -> "$TASK_PAGE$hash" }

        assertEquals(emptyList<String>(), links.filter { link -> RouteTable.route(link) != REVIEW })
    }

    @Test
    fun `a comment fragment on another page changes nothing`() {
        assertEquals(Route.Board(12), RouteTable.route("$SITE/boards/12#comment-9"))
    }

    @Test
    fun `a query other than the web mark leaves a page its screen`() {
        assertEquals(Route.ReviewQueue, RouteTable.route("$SITE/review?utm_source=mail&web=0"))
    }

    @Test
    fun `a trailing slash stays on the web`() {
        assertEquals(emptyList<String>(), SCREEN_PAGES.map { page -> "$page/" }.filterNot(::staysOnWeb))
    }

    @Test
    fun `an empty segment stays on the web`() {
        val links =
            listOf("//review", "/boards//12", "/boards/12//goals/9", "/boards/12/tasks//2701/edit", "//targets/3")

        assertEquals(emptyList<String>(), links.map { path -> "$SITE$path" }.filterNot(::staysOnWeb))
    }

    @Test
    fun `a board id that is not a positive whole number stays on the web`() {
        assertEquals(emptyList<String>(), MALFORMED_IDS.map { id -> "$SITE/boards/$id" }.filterNot(::staysOnWeb))
    }

    @Test
    fun `a task id that is not a positive whole number stays on the web`() {
        val links = MALFORMED_IDS.map { id -> "$SITE/boards/12/tasks/$id/edit" }

        assertEquals(emptyList<String>(), links.filterNot(::staysOnWeb))
    }

    @Test
    fun `a goal or target id that is not a positive whole number stays on the web`() {
        val links = MALFORMED_IDS.flatMap { id -> listOf("$SITE/boards/12/goals/$id", "$SITE/targets/$id") }

        assertEquals(emptyList<String>(), links.filterNot(::staysOnWeb))
    }

    @Test
    fun `the largest id there is still opens its screen`() {
        assertEquals(Route.Target(Int.MAX_VALUE, RouteSource.LINK), RouteTable.route("$SITE/targets/2147483647"))
    }

    @Test
    fun `a page of another site asks for nothing`() {
        val links = listOf(
            "https://stride.example/review",
            "https://www.stridelikeaboss.com.evil.example/review",
            "https://stridelikeaboss.com/review",
            "https://user:secret@www.stridelikeaboss.com/review",
            "https://www.stridelikeaboss.com:8443/review",
            "https://www.stridelikeaboss.com@evil.example/review"
        )

        assertEquals(emptyList<String>(), links.filter { link -> RouteTable.route(link) != null })
    }

    @Test
    fun `a link that is not https asks for nothing`() {
        val links = listOf(
            "http://www.stridelikeaboss.com/review",
            "com.stridelikeaboss.app:/oauth/callback",
            "javascript:alert(1)",
            "file:///data/local/tmp/review",
            "stride:kind=review_requested",
            ""
        )

        assertEquals(emptyList<String>(), links.filter { link -> RouteTable.route(link) != null })
    }

    @Test
    fun `a link that does not parse asks for nothing`() {
        val links = listOf("$SITE/boards/1 2", "$SITE/boards/%zz", "https://[www/review")

        assertEquals(emptyList<String>(), links.filter { link -> RouteTable.route(link) != null })
    }

    private fun staysOnWeb(link: String): Boolean = RouteTable.route(link) == Route.Web("$link?web=1")

    private fun card(decision: DecisionPush, boardId: Int?) = Route.Now(NowCardRef(decision, 2701, boardId))

    private companion object {
        const val SITE = "https://www.stridelikeaboss.com"
        const val TASK_PAGE = "$SITE/boards/12/tasks/2701/edit"
        val REVIEW = Route.Review(2701, 12, RouteSource.LINK)
        val SCREEN_PAGES = listOf(
            "$SITE/review",
            "$SITE/agents",
            "$SITE/boards/12",
            "$SITE/boards/12/goals/9",
            TASK_PAGE,
            "$SITE/targets/3"
        )

        /** A sign, a letter, zero, a leading zero, a fraction, another script's digit, a coded digit and one past Int. */
        val MALFORMED_IDS =
            listOf("+7", "-7", "7a", "abc", "0", "07", "7.5", "%D9%A7", "%37", "2147483648", "99999999999999999999")
    }
}
