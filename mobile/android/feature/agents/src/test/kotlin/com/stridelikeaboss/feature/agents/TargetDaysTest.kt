package com.stridelikeaboss.feature.agents

import java.time.LocalDate
import java.util.Locale
import java.util.TimeZone
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Test

class TargetDaysTest {
    private val zone: TimeZone = TimeZone.getDefault()

    @After
    fun restoreZone() {
        TimeZone.setDefault(zone)
    }

    @Test
    fun `a date west of UTC reads as its own day`() {
        TimeZone.setDefault(TimeZone.getTimeZone("Pacific/Honolulu"))

        assertEquals("Dec 15, 2026", TargetDays.format(DAY, Locale.US))
    }

    @Test
    fun `a date east of UTC reads as its own day`() {
        TimeZone.setDefault(TimeZone.getTimeZone("Pacific/Kiritimati"))

        assertEquals("Dec 15, 2026", TargetDays.format(DAY, Locale.US))
    }

    @Test
    fun `a date is written as the reader's language writes it`() {
        assertEquals("15.12.2026", TargetDays.format(DAY, Locale.GERMANY))
    }

    private companion object {
        val DAY = CalendarDay(LocalDate.of(2026, 12, 15))
    }
}
