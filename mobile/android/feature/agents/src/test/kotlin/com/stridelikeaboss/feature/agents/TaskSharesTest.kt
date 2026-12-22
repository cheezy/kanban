package com.stridelikeaboss.feature.agents

import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Test

class TaskSharesTest {
    @Test
    fun `a half rounds up, as the board's 15 of 24`() {
        assertEquals("63%", TaskShares.format(TaskShare(15, 24), Locale.US))
    }

    @Test
    fun `a half no double can hold exactly rounds up too`() {
        assertEquals("29%", TaskShares.format(TaskShare(57, 200), Locale.US))
    }

    @Test
    fun `less than a half rounds down`() {
        assertEquals("33%", TaskShares.format(TaskShare(1, 3), Locale.US))
    }

    @Test
    fun `no tasks is none done`() {
        assertEquals("0%", TaskShares.format(TaskShare(0, 0), Locale.US))
    }

    @Test
    fun `every task done is the whole`() {
        assertEquals("100%", TaskShares.format(TaskShare(24, 24), Locale.US))
    }

    @Test
    fun `a percent is written as the reader's language writes it`() {
        assertEquals("63\u00a0%", TaskShares.format(TaskShare(15, 24), Locale.GERMANY))
    }
}
