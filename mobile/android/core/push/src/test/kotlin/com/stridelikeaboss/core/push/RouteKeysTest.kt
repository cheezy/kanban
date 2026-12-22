package com.stridelikeaboss.core.push

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** The keys a push and a widget's row say a tap's route with. */
class RouteKeysTest {
    @Test
    fun `the map uses the push's key names and strings`() {
        assertEquals(
            mapOf("kind" to "review_requested", "task_id" to "4812", "board_id" to "12"),
            RouteKeys("review_requested", taskId = 4812, boardId = 12).toMap()
        )
    }

    @Test
    fun `a missing id is left out of the map`() {
        assertEquals(mapOf("kind" to "now"), RouteKeys("now", taskId = null, boardId = null).toMap())
    }

    @Test
    fun `the keys read back as they were written`() {
        val keys = RouteKeys("after_goal_failed", taskId = 4815, boardId = 12)

        assertEquals(keys, RouteKeys.of(keys.toMap()::get))
    }

    // No one push carries all nine: a mention has no decision or target id.
    @Test
    fun `every key a push carries reads back as it was written`() {
        val keys = RouteKeys(
            kind = "mentioned",
            taskId = 4812,
            boardId = 12,
            route = "comments",
            notificationId = 9001,
            decisionId = "review:task:4812",
            targetId = 31,
            commentId = 77,
            collapseId = "mentioned:4812"
        )

        assertEquals("each under a name of its own", 9, keys.toMap().size)
        assertEquals(keys, RouteKeys.of(keys.toMap()::get))
    }

    @Test
    fun `a blank route, decision id or collapse id is left out`() {
        val data = mapOf("kind" to "mentioned", "route" to "", "decision_id" to " ", "collapse_id" to "")

        assertEquals(RouteKeys("mentioned", taskId = null, boardId = null), RouteKeys.of(data::get))
    }

    @Test
    fun `no kind asks for no route`() {
        assertNull(RouteKeys.of(mapOf("task_id" to "4812", "board_id" to "12")::get))
    }

    @Test
    fun `a blank kind asks for no route`() {
        assertNull(RouteKeys.of(mapOf("kind" to " ", "task_id" to "4812")::get))
    }

    @Test
    fun `other keys are ignored`() {
        val data = mapOf("kind" to "claim_expired", "task_id" to "1", "board_id" to "2", "title" to "Example")

        assertEquals(RouteKeys("claim_expired", taskId = 1, boardId = 2), RouteKeys.of(data::get))
    }
}
