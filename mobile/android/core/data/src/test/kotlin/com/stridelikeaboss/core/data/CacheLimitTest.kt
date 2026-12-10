package com.stridelikeaboss.core.data

import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.ParameterizedRobolectricTestRunner

/** Section 11's limits: the last 20 of each opened kind, and every entry of the rest. */
@RunWith(ParameterizedRobolectricTestRunner::class)
internal class CacheLimitTest(private val kind: CacheKind, private val kept: Int) {
    @get:Rule
    internal val rule = CacheRule()

    @Test
    fun `keeps the newest entries up to its limit`() = runTest {
        val cache = rule.cache()
        val epoch = cache.epoch()
        val ids = 1..STORED
        for (id in ids) cache.store("$id", textKey(kind, "$id"), epoch, CacheRule.NOW.plusSeconds(id.toLong()))

        val cached = ids.filter { id -> cache.cached(textKey(kind, "$id")) != null }

        assertEquals(ids.toList().takeLast(kept), cached)
    }

    companion object {
        private const val LIMIT = 20
        private const val STORED = LIMIT + 5

        /** The kinds section 11 keeps "the last 20" of, written out rather than read from [CacheKind]. */
        private val opened = setOf(
            CacheKind.Review,
            CacheKind.Task,
            CacheKind.BoardColumn,
            CacheKind.Target,
            CacheKind.Goal
        )

        @JvmStatic
        @ParameterizedRobolectricTestRunner.Parameters(name = "{0}")
        fun kinds(): List<Array<Any>> = CacheKind.entries
            .filterNot { it == CacheKind.ReviewFile }
            .map { kind -> arrayOf(kind, if (kind in opened) LIMIT else STORED) }
    }
}
