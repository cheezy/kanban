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
