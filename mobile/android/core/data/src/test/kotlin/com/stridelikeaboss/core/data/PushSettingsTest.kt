package com.stridelikeaboss.core.data

import java.time.LocalTime
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** The modes' presets of design section 7.9, and what a change does to the settings. */
class PushSettingsTest {
    private val blocking = setOf(
        PushEvent.REVIEW_REQUESTED,
        PushEvent.TASK_RELEASED,
        PushEvent.CLAIM_EXPIRED,
        PushEvent.GOAL_HOOK_FAILED
    )
    private val settings = PushSettings(
        on = blocking,
        quietHoursEnabled = false,
        quietStart = LocalTime.of(22, 0),
        quietEnd = LocalTime.of(7, 0),
        timeZone = "Europe/London"
    )

    @Test
    fun `Decisions only turns on the four events that block`() {
        assertEquals(blocking, NotifyMode.DECISIONS.events)
    }

    @Test
    fun `Every event turns on all eight`() {
        assertEquals(PushEvent.entries.toSet(), NotifyMode.EVERY.events)
        assertEquals(8, NotifyMode.EVERY.events.size)
    }

    @Test
    fun `switches that follow Decisions only read as that mode`() {
        assertEquals(NotifyMode.DECISIONS, settings.mode)
    }

    @Test
    fun `switches that are all on read as Every event`() {
        assertEquals(NotifyMode.EVERY, settings.copy(on = PushEvent.entries.toSet()).mode)
    }

    @Test
    fun `switches that follow neither mode have none`() {
        assertNull(settings.copy(on = blocking + PushEvent.MENTIONED).mode)
    }

    @Test
    fun `no switch on is neither mode`() {
        assertNull(settings.copy(on = emptySet()).mode)
    }

    @Test
    fun `a mode replaces the switches the person set`() {
        val custom = settings.copy(on = setOf(PushEvent.MENTIONED))

        assertEquals(blocking, custom.with(SettingsChange.Mode(NotifyMode.DECISIONS)).on)
    }

    @Test
    fun `an event turned on joins the others`() {
        assertEquals(
            blocking + PushEvent.MENTIONED,
            settings.with(SettingsChange.Event(PushEvent.MENTIONED, on = true)).on
        )
    }

    @Test
    fun `an event turned off leaves the others`() {
        assertEquals(
            blocking - PushEvent.CLAIM_EXPIRED,
            settings.with(SettingsChange.Event(PushEvent.CLAIM_EXPIRED, on = false)).on
        )
    }

    @Test
    fun `quiet hours turned on with no zone given keep the server's`() {
        val changed = settings.with(SettingsChange.QuietHours(on = true, zone = null))

        assertEquals(settings.copy(quietHoursEnabled = true), changed)
    }

    @Test
    fun `quiet hours turned on take the zone given`() {
        val changed = settings.copy(timeZone = null).with(SettingsChange.QuietHours(on = true, zone = "Asia/Tokyo"))

        assertEquals("Asia/Tokyo", changed.timeZone)
    }

    @Test
    fun `a new start leaves the end and the zone`() {
        val changed = settings.with(SettingsChange.Start(LocalTime.of(23, 30)))

        assertEquals(settings.copy(quietStart = LocalTime.of(23, 30)), changed)
    }

    @Test
    fun `a new end leaves the start and the zone`() {
        val changed = settings.with(SettingsChange.End(LocalTime.of(6, 45)))

        assertEquals(settings.copy(quietEnd = LocalTime.of(6, 45)), changed)
    }

    @Test
    fun `a new zone leaves the clock times`() {
        val changed = settings.with(SettingsChange.Zone("Asia/Tokyo"))

        assertEquals(settings.copy(timeZone = "Asia/Tokyo"), changed)
    }
}
