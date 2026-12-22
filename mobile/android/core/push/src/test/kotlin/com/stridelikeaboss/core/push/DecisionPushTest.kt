package com.stridelikeaboss.core.push

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** The push kinds the server sends, against the decision kinds the API lists. */
class DecisionPushTest {
    @Test
    fun `each push kind names its decision kind`() {
        assertEquals(
            mapOf(
                "review_requested" to "review",
                "task_unclaimed" to "released",
                "claim_expired" to "claim_expired",
                "after_goal_failed" to "hook_failed"
            ),
            DecisionPush.entries.associate { entry -> entry.push to entry.decision }
        )
    }

    @Test
    fun `a push is found by its kind`() {
        assertEquals(DecisionPush.RELEASED, DecisionPush.ofPush("task_unclaimed"))
    }

    @Test
    fun `a decision finds its push`() {
        assertEquals(DecisionPush.HOOK_FAILED, DecisionPush.ofDecision("hook_failed"))
    }

    @Test
    fun `a push kind this app does not know finds nothing`() {
        assertNull(DecisionPush.ofPush("mentioned"))
    }

    @Test
    fun `an empty Ready column has no push`() {
        assertNull(DecisionPush.ofDecision("ready_empty"))
    }
}
