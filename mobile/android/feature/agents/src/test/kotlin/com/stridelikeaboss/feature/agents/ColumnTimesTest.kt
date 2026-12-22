package com.stridelikeaboss.feature.agents

import androidx.test.ext.junit.runners.AndroidJUnit4
import java.time.Duration
import java.time.Instant
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ColumnTimesTest {
    @Test
    fun `minutes read short on screen`() {
        assertEquals("9m", format(Duration.ofMinutes(9)))
    }

    @Test
    fun `minutes read in full when spoken`() {
        assertEquals("9 minutes", format(Duration.ofMinutes(9), spoken = true))
    }

    @Test
    fun `hours leave the minutes out`() {
        assertEquals("2h", format(Duration.ofMinutes(150)))
    }

    @Test
    fun `days leave the hours out`() {
        assertEquals("3d", format(Duration.ofHours(80)))
    }

    @Test
    fun `a task that entered its column after now reads as one that just did`() {
        assertEquals(format(Duration.ZERO), format(Duration.ofMinutes(-5)))
    }

    @Test
    fun `the time is written as the reader's language writes it`() {
        assertEquals("2 Stunden", format(Duration.ofHours(2), spoken = true, locale = Locale.GERMANY))
    }

    private fun format(waited: Duration, spoken: Boolean = false, locale: Locale = Locale.US): String =
        ColumnTimes.format(ColumnTime(since = NOW.minus(waited), now = NOW, spoken = spoken), locale)

    private companion object {
        val NOW: Instant = GoalDetails.fetchedAt
    }
}
