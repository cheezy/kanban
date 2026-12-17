package com.stridelikeaboss.feature.agents

import android.icu.text.RelativeDateTimeFormatter.RelativeDateTimeUnit
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.ParameterizedRobolectricTestRunner

/** The unit a last activity is said in, on each side of each step up. */
@RunWith(ParameterizedRobolectricTestRunner::class)
class LastActiveUnitTest(private val seconds: Long, private val amount: Long, private val unit: RelativeDateTimeUnit) {
    @Test
    fun `says the time in its largest whole unit`() {
        assertEquals(amount to unit, LastActive.largestUnit(seconds))
    }

    companion object {
        private const val MINUTE = 60L
        private const val HOUR = 60 * MINUTE
        private const val DAY = 24 * HOUR

        @JvmStatic
        @ParameterizedRobolectricTestRunner.Parameters(name = "{0}s")
        fun steps(): List<Array<Any>> = listOf(
            arrayOf(0L, 0L, RelativeDateTimeUnit.SECOND),
            arrayOf(MINUTE - 1, MINUTE - 1, RelativeDateTimeUnit.SECOND),
            arrayOf(MINUTE, 1L, RelativeDateTimeUnit.MINUTE),
            arrayOf(HOUR - 1, 59L, RelativeDateTimeUnit.MINUTE),
            arrayOf(HOUR, 1L, RelativeDateTimeUnit.HOUR),
            arrayOf(DAY - 1, 23L, RelativeDateTimeUnit.HOUR),
            arrayOf(DAY, 1L, RelativeDateTimeUnit.DAY),
            arrayOf(7 * DAY - 1, 6L, RelativeDateTimeUnit.DAY),
            arrayOf(7 * DAY, 1L, RelativeDateTimeUnit.WEEK),
            arrayOf(30 * DAY - 1, 4L, RelativeDateTimeUnit.WEEK),
            arrayOf(30 * DAY, 1L, RelativeDateTimeUnit.MONTH),
            arrayOf(365 * DAY - 1, 12L, RelativeDateTimeUnit.MONTH),
            arrayOf(365 * DAY, 1L, RelativeDateTimeUnit.YEAR)
        )
    }
}
