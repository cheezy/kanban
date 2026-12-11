package com.stridelikeaboss.core.data

import androidx.test.ext.junit.runners.AndroidJUnit4
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** The review queue's hold on the cached reviews: what a queue removes and which late stores it refuses. */
@RunWith(AndroidJUnit4::class)
class CacheQueueTest {
    @get:Rule
    internal val rule = CacheRule()

    @Test
    fun `a queue removes the cached reviews it no longer lists with their files`() = runTest {
        val cache = rule.cache()
        cache.store("kept", reviewText(1), cache.epoch())
        cache.store("gone", reviewText(2), cache.epoch())
        cache.store("diff", fileText(2, 0, "v1"), cache.epoch())

        succeeds { cache.forgetReviews(setOf(1), cache.epoch()) }

        assertEquals("kept", cache.cached(reviewText(1))?.value)
        assertNull(cache.cached(reviewText(2)))
        assertNull(cache.cached(fileText(2, 0, "v1")))
    }

    @Test
    fun `a review stored after the queue set out stays`() = runTest {
        val cache = rule.cache()
        val queue = cache.epoch()
        cache.store("opened", reviewText(3), cache.epoch())

        succeeds { cache.forgetReviews(setOf(1), queue) }

        assertEquals("opened", cache.cached(reviewText(3))?.value)
    }

    @Test
    fun `a store that set out before the queue left its review out is refused`() = runTest {
        val cache = rule.cache()
        val early = cache.epoch()
        cache.forgetReviews(setOf(1), cache.epoch())

        failure<CacheException.Superseded> { cache.store("late", reviewText(2), early) }

        assertNull(cache.cached(reviewText(2)))
    }

    @Test
    fun `a store that set out before the queue is kept for a review it lists`() = runTest {
        val cache = rule.cache()
        val early = cache.epoch()
        cache.forgetReviews(setOf(1), cache.epoch())

        succeeds { cache.store("listed", reviewText(1), early) }

        assertEquals("listed", cache.cached(reviewText(1))?.value)
    }

    @Test
    fun `a queue older than the newest removes nothing`() = runTest {
        val cache = rule.cache()
        cache.store("review", reviewText(2), cache.epoch())
        val older = cache.epoch()
        succeeds { cache.forgetReviews(setOf(1, 2), cache.epoch()) }

        succeeds { cache.forgetReviews(setOf(1), older) }

        assertEquals("review", cache.cached(reviewText(2))?.value)
    }

    @Test
    fun `an older queue that left a review out still refuses a store that set out before it`() = runTest {
        val cache = rule.cache()
        val early = cache.epoch()
        val older = cache.epoch()
        cache.forgetReviews(setOf(1, 2), cache.epoch())
        cache.forgetReviews(setOf(1), older)

        failure<CacheException.Superseded> { cache.store("late", reviewText(2), early) }
    }

    @Test
    fun `a newer queue keeps the refusal of an older one that left its review out`() = runTest {
        val cache = rule.cache()
        val early = cache.epoch()
        cache.forgetReviews(setOf(1), cache.epoch())
        cache.forgetReviews(setOf(1, 2), cache.epoch())

        failure<CacheException.Superseded> { cache.store("late", reviewText(2), early) }
    }

    @Test
    fun `an overtaken queue refuses a store that set out before it and removes nothing`() = runTest {
        val cache = rule.cache()
        cache.store("review", reviewText(2), cache.epoch())
        val early = cache.epoch()
        val overtaken = cache.epoch()
        cache.forgetReviews(setOf(1, 2), cache.epoch())

        cache.noteOvertakenQueue(setOf(1), overtaken)

        assertEquals("review", cache.cached(reviewText(2))?.value)
        failure<CacheException.Superseded> { cache.store("late", reviewText(2), early) }
    }

    @Test
    fun `a store that set out after every queue is kept`() = runTest {
        val cache = rule.cache()
        cache.forgetReviews(setOf(1), cache.epoch())

        succeeds { cache.store("new", reviewText(2), cache.epoch()) }

        assertEquals("new", cache.cached(reviewText(2))?.value)
    }

    @Test
    fun `a review stored again with an older epoch keeps its newer one`() = runTest {
        val cache = rule.cache()
        val older = cache.epoch()
        val queue = cache.epoch()
        cache.store("new", reviewText(2), cache.epoch())
        cache.store("older", reviewText(2), older)

        succeeds { cache.forgetReviews(setOf(1), queue) }

        assertEquals("older", cache.cached(reviewText(2))?.value)
    }
}
