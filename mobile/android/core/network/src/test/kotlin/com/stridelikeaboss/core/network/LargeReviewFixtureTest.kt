package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.network.fixtures.FixtureBodies
import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The large change the debug build's `large` stub shows, read through the generated client. */
class LargeReviewFixtureTest {
    private val api = FixtureStrideApi(replacing = FixtureBodies.largeReview())
    private val phone = FixtureStrideApi(replacing = FixtureBodies.largeReview(approvable = false))

    @Test
    fun `the review is a large change of 14 files the device may approve`() = runTest {
        val review = api.getMyReview(TASK).`data`

        assertEquals(14, review.files.size)
        assertEquals(14, review.propertySize.files)
        assertTrue(review.propertySize.largeChange)
        assertTrue(review.approvableHere)
    }

    @Test
    fun `the queue's first review is that change, and the others are the shared ones`() = runTest {
        val queue = api.listMyReviews().`data`
        val shared = FixtureStrideApi().listMyReviews().`data`

        assertEquals(shared.map { row -> row.id }, queue.map { row -> row.id })
        assertEquals(shared.drop(1), queue.drop(1))
        assertFalse(shared.first() == queue.first())
    }

    @Test
    fun `on a phone the review is too large to approve, and still 14 files`() = runTest {
        val review = phone.getMyReview(TASK).`data`

        assertFalse(review.approvableHere)
        assertEquals("too_large_for_phone", review.approvableHereReason?.value)
        assertEquals(14, review.files.size)
    }

    @Test
    fun `on a phone the queue's row offers every action but the approval`() = runTest {
        val shared = FixtureStrideApi().listMyReviews().`data`.first().actions.map { action -> action.value }
        val row = phone.listMyReviews().`data`.first()

        assertTrue("approve" in shared)
        assertEquals(shared - "approve", row.actions.map { action -> action.value })
    }

    private companion object {
        const val TASK = 4812
    }
}
