package com.stridelikeaboss.feature.review

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Which review the Approved toast's Next opens, in the queue's order. */
class ReviewQueueNextTest {
    private fun queue(vararg taskIds: Int): ReviewQueueUiState = ReviewQueueUiState(
        rows = taskIds.map { taskId -> ReviewQueueRow.of(QueuedReviews.all.single { it.taskId == taskId }, NOW) }
    )

    @Test
    fun `next is the review after the approved one`() {
        assertEquals(2690, queue(2701, 2690, 2694).nextAfter(2701))
    }

    @Test
    fun `next after the last review wraps round to the first`() {
        assertEquals(2701, queue(2701, 2690, 2694).nextAfter(2694))
    }

    @Test
    fun `next after a review the queue no longer holds is its first`() {
        assertEquals(2690, queue(2690, 2694).nextAfter(2701))
    }

    @Test
    fun `there is no next when the approved review is the only one`() {
        assertNull(queue(2701).nextAfter(2701))
    }

    @Test
    fun `there is no next when the queue is empty`() {
        assertNull(queue().nextAfter(2701))
    }
}
