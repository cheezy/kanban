package com.stridelikeaboss.app.route

import com.stridelikeaboss.core.push.DecisionPush
import com.stridelikeaboss.core.push.RouteKeys
import org.junit.Assert.assertEquals
import org.junit.Test

/** Which route a push's or a widget row's keys ask for (section 6.20 of the design). */
class RouteTableTest {
    @Test
    fun `a requested review opens the review`() {
        assertEquals(Route.Review(2701, 12), RouteTable.route(RouteKeys("review_requested", 2701, 12)))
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
    fun `a kind this app does not know opens Now`() {
        assertEquals(Route.Now(), RouteTable.route(RouteKeys("now", 2701, 12)))
    }

    private fun card(decision: DecisionPush, boardId: Int?) = Route.Now(NowCardRef(decision, 2701, boardId))
}
