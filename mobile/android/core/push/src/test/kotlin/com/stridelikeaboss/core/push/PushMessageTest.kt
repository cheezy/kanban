package com.stridelikeaboss.core.push

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** What the app reads from a push's data, as `Kanban.Push.PayloadBuilder` writes it. */
class PushMessageTest {
    @Test
    fun `the kind, the route, the ids and the collapse id are read from the data`() {
        val message = message(
            "kind" to "mentioned",
            "route" to "comments",
            "notification_id" to "9001",
            "board_id" to "12",
            "task_id" to "4812",
            "comment_id" to "77",
            "collapse_id" to "mentioned:4812"
        )

        assertEquals(NotificationKind.MENTIONED, message.kind)
        assertEquals(
            RouteKeys(
                kind = "mentioned",
                taskId = 4812,
                boardId = 12,
                route = "comments",
                notificationId = 9001,
                commentId = 77,
                collapseId = "mentioned:4812"
            ),
            message.keys
        )
    }

    @Test
    fun `a decision's id is read from the data`() {
        val message = message("kind" to "review_requested", "route" to "review", "decision_id" to "review:task:4812")

        assertEquals(NotificationKind.REVIEW_REQUESTED, message.kind)
        assertEquals("review:task:4812", message.keys.decisionId)
    }

    @Test
    fun `a target's id is read from the data`() {
        val message = message("kind" to "target_status_changed", "route" to "target", "target_id" to "31")

        assertEquals(NotificationKind.TARGET_STATUS_CHANGED, message.kind)
        assertEquals(31, message.keys.targetId)
    }

    @Test
    fun `the title, the body and the count are read from the data`() {
        val message = message("title" to "W1 is ready", "body" to "Two facts.", "count" to "3")

        assertEquals("W1 is ready", message.title)
        assertEquals("Two facts.", message.body)
        assertEquals(3, message.count)
    }

    @Test
    fun `a message with no kind opens Now`() {
        val message = message("title" to "Example")

        assertNull(message.kind)
        assertEquals("now", message.keys.kind)
    }

    @Test
    fun `a blank kind opens Now`() {
        assertEquals("now", message("kind" to " ").keys.kind)
    }

    @Test
    fun `a message with no kind keeps its other keys`() {
        val keys = message("task_id" to "5", "collapse_id" to "example").keys

        assertEquals(RouteKeys("now", taskId = 5, boardId = null, collapseId = "example"), keys)
    }

    @Test
    fun `an unknown kind keeps its keys`() {
        val message = message("kind" to "task_archived", "task_id" to "5")

        assertNull(message.kind)
        assertEquals("task_archived", message.keys.kind)
        assertEquals(5, message.keys.taskId)
    }

    @Test
    fun `a kind is matched exactly`() {
        assertNull(message("kind" to "Review_Requested").kind)
        assertNull(message("kind" to " review_requested").kind)
    }

    @Test
    fun `a missing collapse id falls back to the message id`() {
        assertEquals("example-message", message("kind" to "mentioned").keys.collapseId)
    }

    @Test
    fun `a blank collapse id falls back to the message id`() {
        assertEquals("example-message", message("kind" to "mentioned", "collapse_id" to "").keys.collapseId)
    }

    @Test
    fun `a message with neither a title nor a body is silent`() {
        assertTrue(message("kind" to "mentioned", "count" to "2").silent)
        assertTrue(message("title" to "", "body" to " ").silent)
    }

    @Test
    fun `a title alone is not silent`() {
        assertFalse(message("title" to "Example").silent)
    }

    @Test
    fun `a body alone is not silent`() {
        assertFalse(message("body" to "Example").silent)
    }

    private fun message(vararg data: Pair<String, String>) = PushMessage.of(mapOf(*data), "example-message")
}
