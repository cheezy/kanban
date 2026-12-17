package com.stridelikeaboss.core.data

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class CacheTaskTest {
    @get:Rule
    internal val rule = CacheRule()

    private val api = FixtureStrideApi()

    @Test
    fun `forgetting a task removes it`() = runTest {
        val cache = rule.cache()
        cache.store(api.getMyTask(TASK), CacheKey.task(TASK), cache.epoch())

        cache.forgetTask(TASK)

        assertNull(cache.cached(CacheKey.task(TASK)))
    }

    @Test
    fun `a task load that set out before the task was forgotten is refused`() = runTest {
        val cache = rule.cache()
        val before = cache.epoch()

        cache.forgetTask(TASK)

        failure<CacheException.Superseded> { cache.store(api.getMyTask(TASK), CacheKey.task(TASK), before) }
        assertNull(cache.cached(CacheKey.task(TASK)))
    }

    @Test
    fun `a task load that set out after the forget is kept`() = runTest {
        val cache = rule.cache()
        cache.forgetTask(TASK)

        succeeds { cache.store(api.getMyTask(TASK), CacheKey.task(TASK), cache.epoch()) }

        assertNotNull(cache.cached(CacheKey.task(TASK)))
    }

    @Test
    fun `forgetting one task leaves other loads alone`() = runTest {
        val cache = rule.cache()
        val before = cache.epoch()
        cache.store(api.getMyTask(OTHER), CacheKey.task(OTHER), before)

        cache.forgetTask(TASK)
        succeeds { cache.store(api.getMyTask(OTHER), CacheKey.task(OTHER), before) }

        assertNotNull(cache.cached(CacheKey.task(OTHER)))
    }

    private companion object {
        const val TASK = 4812
        const val OTHER = 4813
    }
}
