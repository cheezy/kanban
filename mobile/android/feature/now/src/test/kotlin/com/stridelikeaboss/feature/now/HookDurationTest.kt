package com.stridelikeaboss.feature.now

import androidx.test.ext.junit.runners.AndroidJUnit4
import java.time.Duration
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

// android.icu runs on Robolectric's Android.
@RunWith(AndroidJUnit4::class)
class HookDurationTest {
    @Test
    fun `seconds alone read as seconds`() {
        assertEquals("48s", HookDuration.text(Duration.ofSeconds(48), Locale.ENGLISH))
    }

    @Test
    fun `minutes and seconds read as both`() {
        assertEquals("1m 12s", HookDuration.text(Duration.ofSeconds(72), Locale.ENGLISH))
    }

    @Test
    fun `whole minutes leave the seconds out`() {
        assertEquals("2m", HookDuration.text(Duration.ofMinutes(2), Locale.ENGLISH))
    }

    @Test
    fun `hours keep only the next unit`() {
        assertEquals("1h 2m", HookDuration.text(Duration.ofSeconds(3_725), Locale.ENGLISH))
    }

    @Test
    fun `half a second rounds up to the next second`() {
        assertEquals("49s", HookDuration.text(Duration.ofMillis(48_500), Locale.ENGLISH))
    }

    @Test
    fun `no time at all reads as zero seconds`() {
        assertEquals("0s", HookDuration.text(Duration.ZERO, Locale.ENGLISH))
    }

    @Test
    fun `a negative duration reads as zero seconds`() {
        assertEquals("0s", HookDuration.text(Duration.ofSeconds(-5), Locale.ENGLISH))
    }
}
