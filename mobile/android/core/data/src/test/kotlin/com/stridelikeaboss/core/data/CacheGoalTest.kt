package com.stridelikeaboss.core.data

import android.database.sqlite.SQLiteCantOpenDatabaseException
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** The goals the cache keeps, and how a 404 forgets one. [CacheTargetTest] holds the shared removal to its failures. */
@RunWith(AndroidJUnit4::class)
class CacheGoalTest {
    @get:Rule
    internal val rule = CacheRule()

    private val api = FixtureStrideApi()

    @Test
    fun `the last 20 goals opened are kept`() = runTest {
        val cache = rule.cache()
        val epoch = cache.epoch()
        val ids = 1..OPENED
        for (id in ids) {
            cache.store(api.getMyGoal(id), CacheKey.goal(id), epoch, CacheRule.NOW.plusSeconds(id.toLong()))
        }

        assertEquals((3..OPENED).toList(), ids.filter { id -> cache.cached(CacheKey.goal(id)) != null })
    }

    @Test
    fun `opening a kept goal again keeps it over the others`() = runTest {
        val cache = rule.cache()
        val epoch = cache.epoch()
        for (id in 1..LIMIT) {
            cache.store(api.getMyGoal(id), CacheKey.goal(id), epoch, CacheRule.NOW.plusSeconds(id.toLong()))
        }

        cache.store(api.getMyGoal(1), CacheKey.goal(1), epoch, CacheRule.NOW.plusSeconds(100))
        cache.store(api.getMyGoal(99), CacheKey.goal(99), epoch, CacheRule.NOW.plusSeconds(101))

        assertNotNull(cache.cached(CacheKey.goal(1)))
        assertNull(cache.cached(CacheKey.goal(2)))
    }

    @Test
    fun `forgetting a goal removes it and leaves the others`() = runTest {
        val cache = rule.cache()
        cache.store(api.getMyGoal(GOAL), CacheKey.goal(GOAL), cache.epoch())
        cache.store(api.getMyGoal(OTHER), CacheKey.goal(OTHER), cache.epoch())

        cache.forgetGoal(GOAL)

        assertNull(cache.cached(CacheKey.goal(GOAL)))
        assertNotNull(cache.cached(CacheKey.goal(OTHER)))
    }

    @Test
    fun `forgetting a goal leaves the target of the same id`() = runTest {
        val cache = rule.cache()
        cache.store(api.getMyTarget(GOAL), CacheKey.target(GOAL), cache.epoch())

        cache.forgetGoal(GOAL)

        assertNotNull(cache.cached(CacheKey.target(GOAL)))
    }

    @Test
    fun `a goal load that set out before the goal was forgotten is refused`() = runTest {
        val cache = rule.cache()
        val before = cache.epoch()

        cache.forgetGoal(GOAL)

        failure<CacheException.Superseded> { cache.store(api.getMyGoal(GOAL), CacheKey.goal(GOAL), before) }
        assertNull(cache.cached(CacheKey.goal(GOAL)))
    }

    @Test
    fun `a goal forgotten while the database is shut stays missing at the next launch`() = runTest {
        val before = rule.cache()
        before.store(api.getMyGoal(GOAL), CacheKey.goal(GOAL), before.epoch())
        val shut = rule.cache(openDatabase = { throw SQLiteCantOpenDatabaseException("unable to open database file") })

        failure<CacheException.Unavailable> { shut.forgetGoal(GOAL) }

        assertNull(rule.cache().cached(CacheKey.goal(GOAL)))
    }

    private companion object {
        const val GOAL = 4790
        const val OTHER = 7
        const val LIMIT = 20
        const val OPENED = LIMIT + 2
    }
}
