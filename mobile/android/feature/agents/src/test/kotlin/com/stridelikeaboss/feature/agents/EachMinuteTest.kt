package com.stridelikeaboss.feature.agents

import java.time.Clock
import java.time.Instant
import java.time.ZoneId
import java.time.ZoneOffset
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.currentTime
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class EachMinuteTest {
    private val counted = mutableListOf<Long>()

    @Test
    fun `counts at once, then on the clock's own minutes`() = runTest {
        backgroundScope.launch { eachMinute(clock()) { counted += currentTime } }
        testScheduler.advanceTimeBy(100_000)
        runCurrent()

        assertEquals(listOf(0L, 40_000L, 100_000L), counted)
    }

    /** A clock that starts 20 seconds into a minute and moves with the test's virtual time. */
    private fun TestScope.clock(): Clock = object : Clock() {
        override fun getZone(): ZoneId = ZoneOffset.UTC

        override fun withZone(zone: ZoneId): Clock = this

        override fun instant(): Instant = Instant.parse("2026-12-17T14:00:20Z").plusMillis(currentTime)
    }
}
