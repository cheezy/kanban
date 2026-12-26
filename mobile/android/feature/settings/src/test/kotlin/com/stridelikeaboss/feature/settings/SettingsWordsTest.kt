package com.stridelikeaboss.feature.settings

import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.data.PushEvent
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.StatusTone
import java.time.Instant
import java.util.Locale
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** The events' words and dots, the signed-in day, and when Settings makes room for large text. */
@RunWith(AndroidJUnit4::class)
class SettingsWordsTest {
    @Test
    fun `the decisions are in the board's order with their own words and dots`() {
        val rows = SettingsEvent.all(DECISIONS_ONLY, decisions = true)

        assertEquals(
            listOf(
                DesignR.string.settings_event_review_requested,
                DesignR.string.settings_event_task_unclaimed,
                DesignR.string.settings_event_claim_expired,
                DesignR.string.settings_event_after_goal_failed
            ),
            rows.map { row -> row.title }
        )
        assertEquals(
            listOf(StatusTone.Review, StatusTone.Ready, StatusTone.Doing, StatusTone.Blocked),
            rows.map { row -> row.tone }
        )
    }

    @Test
    fun `the updates are in the board's order with their own words and dots`() {
        val rows = SettingsEvent.all(DECISIONS_ONLY, decisions = false)

        assertEquals(
            listOf(
                DesignR.string.settings_event_task_reviewed,
                DesignR.string.settings_event_goal_completed,
                DesignR.string.settings_event_target_status_changed,
                DesignR.string.settings_event_mentioned,
                DesignR.string.settings_event_agent_waiting
            ),
            rows.map { row -> row.title }
        )
        assertEquals(
            listOf(StatusTone.Done, StatusTone.Done, StatusTone.Doing, null, StatusTone.Ready),
            rows.map { row -> row.tone }
        )
    }

    @Test
    fun `an event is on only when its own switch is`() {
        val on = SettingsEvent.all(NEITHER_MODE, decisions = true) + SettingsEvent.all(NEITHER_MODE, decisions = false)

        assertEquals(
            listOf(
                PushEvent.REVIEW_REQUESTED,
                PushEvent.TASK_RELEASED,
                PushEvent.GOAL_HOOK_FAILED,
                PushEvent.MENTIONED
            ),
            on.filter { row -> row.on }.map { row -> row.event }
        )
    }

    @Test
    fun `there are no events before there are settings`() {
        assertEquals(emptyList<SettingsEvent>(), SettingsEvent.all(null, decisions = true))
    }

    @Test
    fun `the signed-in day has its year in the reader's order`() {
        val clock = SettingsClock(is24Hour = true, zone = TimeZone.getTimeZone("Europe/London"))

        assertEquals("11 Nov 2026", clock.day(SAM.signedInAt, Locale.UK))
        assertEquals("2026年11月11日", clock.day(SAM.signedInAt, Locale.JAPAN))
    }

    @Test
    fun `the signed-in day is the device's, not the server's`() {
        val late = Instant.parse("2026-11-11T23:30:00Z")
        val tokyo = SettingsClock(is24Hour = true, zone = TimeZone.getTimeZone("Asia/Tokyo"))
        val london = SettingsClock(is24Hour = true, zone = TimeZone.getTimeZone("Europe/London"))

        assertEquals("12 Nov 2026", tokyo.day(late, Locale.UK))
        assertEquals("11 Nov 2026", london.day(late, Locale.UK))
    }

    @Test
    fun `rows stack from one and a half times the text size`() {
        assertFalse(SettingsLayout.stacks(1.49f))
        assertTrue(SettingsLayout.stacks(1.5f))
    }

    @Test
    fun `a time is typed at large text or in a low window`() {
        assertFalse(SettingsLayout.typesTime(1f, 600.dp))
        assertTrue(SettingsLayout.typesTime(1f, 599.dp))
        assertTrue(SettingsLayout.typesTime(2f, 914.dp))
    }
}
