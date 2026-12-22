package com.stridelikeaboss.feature.settings

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.data.NotifyMode
import com.stridelikeaboss.core.data.PushEvent
import com.stridelikeaboss.core.data.SettingsChange
import com.stridelikeaboss.core.designsystem.R as DesignR
import java.time.LocalTime
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** What Settings shows for the state it is in. */
@RunWith(AndroidJUnit4::class)
class SettingsUiStateTest {
    private val loaded = SettingsUiState(account = SAM, stored = DECISIONS_ONLY, fetchedAt = FETCHED)

    @Test
    fun `nothing read yet is loading`() {
        assertEquals(SettingsContent.LOADING, SettingsUiState().content)
        assertEquals(SettingsContent.LOADING, SettingsUiState(online = false).content)
    }

    @Test
    fun `a plan that ended hides the settings that were there`() {
        assertEquals(SettingsContent.PLAN_REQUIRED, loaded.copy(planRequired = true).content)
        assertNull(loaded.copy(planRequired = true, online = false).offlineSince)
    }

    @Test
    fun `changes on their way show over what is stored`() {
        val state = loaded.copy(
            pending = listOf(SettingsChange.Mode(NotifyMode.EVERY), SettingsChange.End(LocalTime.of(8, 0)))
        )

        assertEquals(PushEvent.entries.toSet(), state.settings?.on)
        assertEquals(LocalTime.of(8, 0), state.quietHours?.end)
        assertEquals(DECISIONS_ONLY, state.stored)
    }

    @Test
    fun `quiet hours the server holds no zone for show in the device's`() {
        val state = loaded.copy(stored = DECISIONS_ONLY.copy(timeZone = null), deviceZone = "Asia/Tokyo")

        assertEquals("Asia/Tokyo", state.quietHours?.zone)
    }

    @Test
    fun `quiet hours the server holds a zone for never show in the device's`() {
        assertEquals("Europe/London", loaded.copy(deviceZone = "Asia/Tokyo").quietHours?.zone)
    }

    @Test
    fun `an up-to-date state is not offline`() {
        assertNull(loaded.offlineSince)
        assertFalse(loaded.canRetry)
        assertTrue(loaded.canChange)
    }

    @Test
    fun `offline there is no Try again, which could not work`() {
        val state = loaded.copy(online = false, lastLoadFailed = true)

        assertFalse(state.canRetry)
        assertEquals(FETCHED, state.offlineSince)
    }

    @Test
    fun `Try again goes while it is on its way`() {
        assertTrue(loaded.copy(lastLoadFailed = true).canRetry)
        assertFalse(loaded.copy(lastLoadFailed = true, retrying = true).canRetry)
    }

    @Test
    fun `nothing changes while the device is signed out`() {
        assertFalse(loaded.copy(signingOut = true).canChange)
    }

    @Test
    fun `Custom shows only for switches that follow neither mode`() {
        assertFalse(loaded.showsCustom)
        assertFalse(SettingsUiState().showsCustom)
        assertTrue(loaded.copy(stored = NEITHER_MODE).showsCustom)
    }

    @Test
    fun `an admin can sign out the device of a person who is not one`() {
        assertEquals(DesignR.string.settings_signed_in_admin, loaded.signedInText)
    }

    @Test
    fun `an admin is told of no admin`() {
        val admin = loaded.copy(account = SAM.copy(adminCanSignOut = false))

        assertEquals(DesignR.string.settings_signed_in, admin.signedInText)
    }

    @Test
    fun `a person not known yet is told of no admin`() {
        assertEquals(DesignR.string.settings_signed_in, SettingsUiState().signedInText)
    }

    @Test
    fun `a notice shows under its own field alone`() {
        val state = loaded.copy(notice = SettingsNotice(DesignR.string.settings_not_saved, SettingsField.ENDS))

        assertEquals(
            listOf(SettingsField.ENDS),
            SettingsField.entries.filter { field -> state.noticeAt(field) != null }
        )
    }

    @Test
    fun `a notice for a row that quiet hours hide shows under their switch`() {
        val state = loaded.copy(
            stored = DECISIONS_ONLY.copy(quietHoursEnabled = false),
            notice = SettingsNotice(DesignR.string.settings_zone_unknown, SettingsField.ZONE)
        )

        assertEquals(DesignR.string.settings_zone_unknown, state.noticeAt(SettingsField.QUIET_HOURS))
        assertNull(state.noticeAt(SettingsField.ZONE))
    }

    @Test
    fun `a notice for a mode stays there while quiet hours are off`() {
        val state = loaded.copy(
            stored = DECISIONS_ONLY.copy(quietHoursEnabled = false),
            notice = SettingsNotice(DesignR.string.settings_not_saved, SettingsField.MODES)
        )

        assertEquals(DesignR.string.settings_not_saved, state.noticeAt(SettingsField.MODES))
    }

    @Test
    fun `the zone in use is chosen under its older name too`() {
        val state = loaded.copy(stored = DECISIONS_ONLY.copy(timeZone = "Asia/Kolkata"))

        assertTrue(state.isChosen(ZoneChoice("Asia/Calcutta", "Kolkata", "India Standard Time")))
        assertFalse(state.isChosen(ZoneChoice("Asia/Colombo", "Colombo", "India Standard Time")))
        assertFalse(SettingsUiState().isChosen(ZoneChoice("Asia/Colombo", "Colombo", "India Standard Time")))
    }

    @Test
    fun `no zone matches only once a search has answered`() {
        assertNull(loaded.noZones)
        assertNull(loaded.copy(zones = ZoneResults("tok", listOf(ZoneChoice("Asia/Tokyo", "Tokyo", "")))).noZones)
        assertEquals("mars", loaded.copy(zones = ZoneResults("mars", emptyList())).noZones)
    }

    @Test
    fun `losing the settings closes the time picker and leaves the sign-out question`() {
        assertNull(loaded.copy(dialog = SettingsDialog.STARTS).withoutChanging().dialog)
        assertEquals(
            SettingsDialog.SIGN_OUT,
            loaded.copy(dialog = SettingsDialog.SIGN_OUT).withoutChanging().dialog
        )
    }

    @Test
    fun `a change belongs to the part of Settings it is made in`() {
        val fields = listOf(
            SettingsChange.Mode(NotifyMode.EVERY),
            SettingsChange.Event(PushEvent.GOAL_HOOK_FAILED, on = true),
            SettingsChange.Event(PushEvent.MENTIONED, on = true),
            SettingsChange.QuietHours(on = true, zone = null),
            SettingsChange.Start(LocalTime.MIDNIGHT),
            SettingsChange.End(LocalTime.MIDNIGHT),
            SettingsChange.Zone("Asia/Tokyo")
        ).map { change -> change.field }

        assertEquals(SettingsField.entries.toList(), fields)
    }
}
