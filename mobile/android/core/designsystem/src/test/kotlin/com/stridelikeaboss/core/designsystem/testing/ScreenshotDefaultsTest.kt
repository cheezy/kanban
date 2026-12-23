package com.stridelikeaboss.core.designsystem.testing

import androidx.test.ext.junit.runners.AndroidJUnit4
import java.util.Locale
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

/** What a screenshot draws with when its test names no time zone or language, on every machine. */
@RunWith(AndroidJUnit4::class)
class ScreenshotDefaultsTest {
    @Test
    fun `the time zone is UTC`() {
        assertEquals("UTC", TimeZone.getDefault().id)
    }

    @Test
    fun `the language is English`() {
        assertEquals(Locale.US, Locale.getDefault())
    }
}
