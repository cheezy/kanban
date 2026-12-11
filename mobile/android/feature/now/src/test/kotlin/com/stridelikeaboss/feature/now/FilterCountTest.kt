package com.stridelikeaboss.feature.now

import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Test

class FilterCountTest {
    @Test
    fun `a count groups its thousands as the locale does`() {
        assertEquals("1.234", FilterCount.text(1_234, Locale.GERMAN))
    }

    @Test
    fun `a small count reads as its digits`() {
        assertEquals("7", FilterCount.text(7, Locale.ENGLISH))
    }
}
