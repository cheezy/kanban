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

    private companion object {
        const val TASK = 4812
    }
}
