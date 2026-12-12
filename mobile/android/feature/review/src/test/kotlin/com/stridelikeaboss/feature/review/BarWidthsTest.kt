package com.stridelikeaboss.feature.review

import org.junit.Assert.assertEquals
import org.junit.Test

/** How the pinned bar shares its width between Request changes and Approve. */
class BarWidthsTest {
    @Test
    fun `two labels that fit their halves get equal halves`() {
        assertEquals(listOf(146, 146), barWidths(total = 300, gap = 8, wants = listOf(120, 100)))
    }

    @Test
    fun `a first label wider than its half keeps its line and the second takes the rest`() {
        assertEquals(listOf(180, 112), barWidths(total = 300, gap = 8, wants = listOf(180, 100)))
    }

    @Test
    fun `a second label wider than its half keeps its line and the first takes the rest`() {
        assertEquals(listOf(92, 200), barWidths(total = 300, gap = 8, wants = listOf(90, 200)))
    }

    @Test
    fun `two labels that cannot share one line go back to equal halves`() {
        assertEquals(listOf(146, 146), barWidths(total = 300, gap = 8, wants = listOf(200, 150)))
    }
}
