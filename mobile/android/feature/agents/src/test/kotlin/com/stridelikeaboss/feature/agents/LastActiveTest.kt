package com.stridelikeaboss.feature.agents

import androidx.test.ext.junit.runners.AndroidJUnit4
import java.time.Duration
import java.time.Instant
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

// android.icu runs on Robolectric's Android.
@RunWith(AndroidJUnit4::class)
class LastActiveTest {
    private val now = Instant.parse("2026-12-17T14:00:00Z")

    @Test
    fun `minutes read as minutes ago`() {
        assertEquals("22 minutes ago", text(Duration.ofMinutes(22), Locale.ENGLISH))
    }

    @Test
    fun `a day reads as yesterday`() {
        assertEquals("yesterday", text(Duration.ofDays(1), Locale.ENGLISH))
    }

    @Test
    fun `nine days read as last week`() {
        assertEquals("last week", text(Duration.ofDays(9), Locale.ENGLISH))
    }

    @Test
    fun `German says it in German`() {
        assertEquals("vor 3 Stunden", text(Duration.ofHours(3), Locale.GERMAN))
    }

    @Test
    fun `a time after now from a clock running ahead reads as now`() {
        assertEquals(
            LastActive.time(RelativeTime(now, now), Locale.ENGLISH),
            LastActive.time(RelativeTime(now.plusSeconds(300), now), Locale.ENGLISH)
        )
    }

    private fun text(ago: Duration, locale: Locale): String = LastActive.time(RelativeTime(now.minus(ago), now), locale)
}
