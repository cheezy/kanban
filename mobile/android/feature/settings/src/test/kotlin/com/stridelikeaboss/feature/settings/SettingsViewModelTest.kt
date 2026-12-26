package com.stridelikeaboss.feature.settings

import androidx.lifecycle.ViewModelStore
import com.stridelikeaboss.core.data.CachedSettings
import com.stridelikeaboss.core.data.NotifyMode
import com.stridelikeaboss.core.data.PushEvent
import com.stridelikeaboss.core.data.SaveRefusal
import com.stridelikeaboss.core.data.SettingsChange
import com.stridelikeaboss.core.data.SettingsLoad
import com.stridelikeaboss.core.data.SettingsSave
import com.stridelikeaboss.core.data.events
import com.stridelikeaboss.core.designsystem.R as DesignR
import dagger.Lazy
import java.time.LocalTime
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** Settings over fakes of the server, the push token and the device's session. */
class SettingsViewModelTest {
    // One scheduler for Main and the test body, so runTest drives the view model's scope.
    private val main = StandardTestDispatcher()
    private val source = FakeSettingsSource()
    private val device = FakeDevice()
    private var phoneZone = "Asia/Kolkata"
    private var built = 0
    private val services by lazy {
        built += 1
        SettingsServices(source, DeviceSignOut(device, device), { phoneZone }, main)
    }
    private val viewModel by lazy { SettingsViewModel(Lazy { services }) }
    private val state: SettingsUiState get() = viewModel.uiState.value

    @Before
    fun setMain() {
        Dispatchers.setMain(main)
    }

    @After
    fun resetMain() {
        Dispatchers.resetMain()
    }

    @Test
    fun `choosing a mode presets the switches`() = runTest(main) {
        opened()

        viewModel.change(SettingsChange.Mode(NotifyMode.EVERY))
        runCurrent()

        assertEquals(PushEvent.entries.toSet(), source.held.on)
        assertEquals(listOf(true, true, true, true, true), state.updates.map { row -> row.on })
        assertEquals(listOf(false, true), state.modes.map { mode -> mode.chosen })
    }

    @Test
    fun `a switch can differ from its preset`() = runTest(main) {
        opened()

        viewModel.change(SettingsChange.Event(PushEvent.CLAIM_EXPIRED, on = false))
        runCurrent()

        assertEquals(listOf(SettingsChange.Event(PushEvent.CLAIM_EXPIRED, on = false)), source.saves)
        assertEquals(NotifyMode.DECISIONS.events - PushEvent.CLAIM_EXPIRED, state.settings?.on)
        assertEquals(listOf(false, false), state.modes.map { mode -> mode.chosen })
        assertTrue(state.showsCustom)
    }

    @Test
    fun `sign out revokes and wipes`() = runTest(main) {
        opened()

        signOut()

        assertTrue("revoke" in device.steps)
        assertTrue("wipe" in device.steps)
        assertTrue("clear" in device.steps)
    }

    @Test
    fun `a save error restores the previous value`() = runTest(main) {
        opened()
        source.saveWaits = CompletableDeferred()
        source.answers += SettingsSave.Refused(SaveRefusal.NOT_SAVED)

        viewModel.change(SettingsChange.QuietHours(on = false, zone = null))
        runCurrent()
        assertFalse(state.quietHoursOn)
        source.saveWaits?.complete(Unit)
        runCurrent()

        assertTrue(state.quietHoursOn)
        assertEquals(DesignR.string.settings_not_saved, state.noticeAt(SettingsField.QUIET_HOURS))
    }

    @Test
    fun `quiet hours keep their zone when the phone's changes`() = runTest(main) {
        opened()

        phoneZone = "America/New_York"
        viewModel.start()
        viewModel.change(SettingsChange.Start(LocalTime.of(23, 0)))
        runCurrent()

        assertEquals("Europe/London", state.quietHours?.zone)
        assertEquals("Europe/London", source.held.timeZone)
        assertEquals(LocalTime.of(23, 0), source.held.quietStart)
        assertEquals(LocalTime.of(7, 0), source.held.quietEnd)
    }

    @Test
    fun `sign out wipes even when the revoke call fails`() = runTest(main) {
        device.failing += "revoke"
        opened()

        signOut()

        assertEquals(FakeDevice.ONLINE_STEPS, device.steps)
    }

    @Test
    fun `sign out runs its steps in order`() = runTest(main) {
        opened()

        signOut()

        assertEquals(listOf("unregister", "revoke", "forget", "wipe", "clear"), device.steps)
    }

    @Test
    fun `offline sign out skips the server calls`() = runTest(main) {
        opened()
        source.connected.value = false
        runCurrent()

        signOut()

        assertEquals(listOf("forget", "wipe", "clear"), device.steps)
    }

    @Test
    fun `only one save is in flight`() = runTest(main) {
        opened()
        source.saveWaits = CompletableDeferred()

        viewModel.change(SettingsChange.Event(PushEvent.MENTIONED, on = true))
        viewModel.change(SettingsChange.Event(PushEvent.GOAL_COMPLETED, on = true))
        runCurrent()
        assertEquals(listOf(SettingsChange.Event(PushEvent.MENTIONED, on = true)), source.saves)
        source.saveWaits?.complete(Unit)
        runCurrent()

        assertEquals(1, source.mostAtOnce)
        assertEquals(2, source.saves.size)
        assertEquals(DECISIONS_ONLY.on + PushEvent.MENTIONED + PushEvent.GOAL_COMPLETED, state.settings?.on)
    }

    @Test
    fun `a mode sends all nine switches`() = runTest(main) {
        source.held = NEITHER_MODE
        opened()

        viewModel.change(SettingsChange.Mode(NotifyMode.DECISIONS))
        runCurrent()

        assertEquals(listOf<SettingsChange>(SettingsChange.Mode(NotifyMode.DECISIONS)), source.saves)
        assertEquals(listOf(true, true, true, true), state.decisions.map { row -> row.on })
        assertEquals(listOf(false, false, false, false, false), state.updates.map { row -> row.on })
    }

    @Test
    fun `a start equal to the end is refused`() = runTest(main) {
        opened()

        viewModel.change(SettingsChange.Start(LocalTime.of(7, 0)))
        runCurrent()

        assertEquals(emptyList<SettingsChange>(), source.saves)
        assertEquals(LocalTime.of(22, 0), state.settings?.quietStart)
        assertEquals(DesignR.string.settings_quiet_same_time, state.noticeAt(SettingsField.STARTS))
    }

    @Test
    fun `a 422 shows under its field`() = runTest(main) {
        source.answers += SettingsSave.Refused(SaveRefusal.ZONE_UNKNOWN)
        opened()

        viewModel.change(SettingsChange.Zone("Mars/Olympus_Mons"))
        runCurrent()

        assertEquals(DesignR.string.settings_zone_unknown, state.noticeAt(SettingsField.ZONE))
        assertNull(state.noticeAt(SettingsField.STARTS))
        assertEquals("Europe/London", state.quietHours?.zone)
    }

    @Test
    fun `plan required shows the locked state`() = runTest(main) {
        source.loadAnswer = SettingsLoad.PlanRequired

        opened()

        assertEquals(SettingsContent.PLAN_REQUIRED, state.content)
        assertFalse(state.canChange)
        assertTrue(state.canSignOut)
    }

    @Test
    fun `an end equal to the start is refused under Ends`() = runTest(main) {
        opened()

        viewModel.change(SettingsChange.End(LocalTime.of(22, 0)))
        runCurrent()

        assertEquals(emptyList<SettingsChange>(), source.saves)
        assertEquals(DesignR.string.settings_quiet_same_time, state.noticeAt(SettingsField.ENDS))
    }

    @Test
    fun `quiet hours across midnight are saved as they are`() = runTest(main) {
        source.held = DECISIONS_ONLY.copy(quietStart = LocalTime.of(1, 0))
        opened()

        viewModel.change(SettingsChange.Start(LocalTime.of(23, 30)))
        runCurrent()

        assertEquals(listOf<SettingsChange>(SettingsChange.Start(LocalTime.of(23, 30))), source.saves)
        assertNull(state.notice)
    }

    @Test
    fun `quiet hours that end at midnight are saved`() = runTest(main) {
        opened()

        viewModel.change(SettingsChange.End(LocalTime.MIDNIGHT))
        runCurrent()

        assertEquals(LocalTime.MIDNIGHT, source.held.quietEnd)
        assertNull(state.notice)
    }

    @Test
    fun `quiet hours turned on with no zone held take the phone's`() = runTest(main) {
        source.held = DECISIONS_ONLY.copy(quietHoursEnabled = false, timeZone = null)
        opened()
        assertEquals("Asia/Kolkata", state.quietHours?.zone)

        viewModel.change(SettingsChange.QuietHours(on = true, zone = null))
        runCurrent()

        assertEquals(listOf<SettingsChange>(SettingsChange.QuietHours(on = true, zone = "Asia/Kolkata")), source.saves)
        assertEquals("Asia/Kolkata", state.settings?.timeZone)
    }

    @Test
    fun `quiet hours turned on with a zone held send no zone`() = runTest(main) {
        source.held = DECISIONS_ONLY.copy(quietHoursEnabled = false)
        opened()

        viewModel.change(SettingsChange.QuietHours(on = true, zone = null))
        runCurrent()

        assertEquals(listOf<SettingsChange>(SettingsChange.QuietHours(on = true, zone = null)), source.saves)
    }

    @Test
    fun `quiet hours turned off with no zone held send no zone`() = runTest(main) {
        source.held = DECISIONS_ONLY.copy(timeZone = null)
        opened()

        viewModel.change(SettingsChange.QuietHours(on = false, zone = null))
        runCurrent()

        assertEquals(listOf<SettingsChange>(SettingsChange.QuietHours(on = false, zone = null)), source.saves)
    }

    @Test
    fun `a change to what already shows is not sent`() = runTest(main) {
        opened()

        viewModel.change(SettingsChange.Mode(NotifyMode.DECISIONS))
        runCurrent()

        assertEquals(emptyList<SettingsChange>(), source.saves)
    }

    @Test
    fun `a refused change leaves the next one on its way`() = runTest(main) {
        opened()
        source.answers += SettingsSave.Refused(SaveRefusal.NOT_SAVED)

        viewModel.change(SettingsChange.Event(PushEvent.MENTIONED, on = true))
        viewModel.change(SettingsChange.End(LocalTime.of(8, 0)))
        runCurrent()

        assertEquals(DECISIONS_ONLY.copy(quietEnd = LocalTime.of(8, 0)), source.held)
        assertEquals(DECISIONS_ONLY.copy(quietEnd = LocalTime.of(8, 0)), state.settings)
        assertEquals(DesignR.string.settings_not_saved, state.noticeAt(SettingsField.UPDATES))
    }

    @Test
    fun `the next change clears the last notice`() = runTest(main) {
        opened()
        viewModel.change(SettingsChange.Start(LocalTime.of(7, 0)))

        viewModel.change(SettingsChange.Start(LocalTime.of(21, 0)))

        assertNull(state.notice)
    }

    @Test
    fun `a notice can be closed`() = runTest(main) {
        opened()
        viewModel.change(SettingsChange.Start(LocalTime.of(7, 0)))

        viewModel.dismissNotice()

        assertNull(state.notice)
    }

    @Test
    fun `a change saved after the first is sent too`() = runTest(main) {
        opened()
        viewModel.change(SettingsChange.Event(PushEvent.MENTIONED, on = true))
        runCurrent()

        viewModel.change(SettingsChange.Event(PushEvent.MENTIONED, on = false))
        runCurrent()

        assertEquals(DECISIONS_ONLY, source.held)
        assertEquals(SAVED, state.fetchedAt)
    }

    @Test
    fun `a read that set out before a save never puts the older settings back`() = runTest(main) {
        opened()
        source.loadWaits = CompletableDeferred()
        viewModel.start()
        runCurrent()
        viewModel.change(SettingsChange.Event(PushEvent.MENTIONED, on = true))
        runCurrent()

        source.loadWaits?.complete(Unit)
        runCurrent()

        assertEquals(DECISIONS_ONLY.on + PushEvent.MENTIONED, state.settings?.on)
        assertEquals(false, source.shown)
    }

    @Test
    fun `an older read never replaces a newer one`() = runTest(main) {
        val older = CompletableDeferred<Unit>()
        opened()
        source.loadWaits = older
        viewModel.start()
        runCurrent()
        source.loadWaits = null
        source.held = NEITHER_MODE
        viewModel.start()
        runCurrent()

        older.complete(Unit)
        runCurrent()

        assertEquals(NEITHER_MODE, state.settings)
    }

    @Test
    fun `an older failure never marks a newer answer offline`() = runTest(main) {
        val older = CompletableDeferred<Unit>()
        source.loadWaits = older
        source.loadAnswer = SettingsLoad.Failed
        opened()
        source.loadWaits = null
        source.loadAnswer = SettingsLoad.Loaded
        viewModel.start()
        runCurrent()

        older.complete(Unit)
        runCurrent()

        assertNull(state.offlineSince)
        assertTrue(state.canChange)
    }

    @Test
    fun `opening loads the settings and the person`() = runTest(main) {
        viewModel.start()
        assertEquals(SettingsContent.LOADING, state.content)

        runCurrent()

        assertEquals(SettingsContent.SETTINGS, state.content)
        assertEquals(DECISIONS_ONLY, state.settings)
        assertEquals(FETCHED, state.fetchedAt)
        assertEquals(SAM, state.account)
    }

    @Test
    fun `a failed first read shows the saved copy as offline`() = runTest(main) {
        source.loadAnswer = SettingsLoad.Failed
        source.kept = CachedSettings(NEITHER_MODE, SAVED)

        opened()

        assertEquals(NEITHER_MODE, state.settings)
        assertEquals(SAVED, state.offlineSince)
        assertTrue(state.canRetry)
        assertFalse(state.canChange)
    }

    @Test
    fun `a failed read with nothing saved offers Try again`() = runTest(main) {
        source.loadAnswer = SettingsLoad.Failed

        opened()

        assertEquals(SettingsContent.FAILED, state.content)
        assertTrue(state.canRetry)
    }

    @Test
    fun `a failed read keeps what already shows`() = runTest(main) {
        opened()
        source.loadAnswer = SettingsLoad.Failed
        source.kept = CachedSettings(NEITHER_MODE, SAVED)

        viewModel.start()
        runCurrent()

        assertEquals(DECISIONS_ONLY, state.settings)
        assertEquals(FETCHED, state.offlineSince)
    }

    @Test
    fun `offline with nothing saved says so`() = runTest(main) {
        source.connected.value = false
        source.loadAnswer = SettingsLoad.Failed

        opened()

        assertEquals(SettingsContent.NOTHING_SAVED, state.content)
        assertFalse(state.canRetry)
    }

    @Test
    fun `Try again loads what failed`() = runTest(main) {
        source.loadAnswer = SettingsLoad.Failed
        opened()
        source.loadAnswer = SettingsLoad.Loaded

        viewModel.retry()
        assertEquals(SettingsContent.LOADING, state.content)
        runCurrent()

        assertEquals(SettingsContent.SETTINGS, state.content)
        assertFalse(state.retrying)
        assertTrue(state.canChange)
    }

    @Test
    fun `Try again pressed twice asks once`() = runTest(main) {
        source.loadAnswer = SettingsLoad.Failed
        opened()

        viewModel.retry()
        viewModel.retry()
        runCurrent()

        assertEquals(2, source.loads)
    }

    @Test
    fun `losing the connection stops changes and closes their dialog`() = runTest(main) {
        opened()
        viewModel.open(SettingsDialog.ZONE)

        source.connected.value = false
        runCurrent()
        viewModel.change(SettingsChange.Mode(NotifyMode.EVERY))
        runCurrent()

        assertNull(state.dialog)
        assertEquals(FETCHED, state.offlineSince)
        assertEquals(emptyList<SettingsChange>(), source.saves)
    }

    @Test
    fun `the connection coming back loads again`() = runTest(main) {
        opened()
        source.connected.value = false
        runCurrent()

        source.connected.value = true
        runCurrent()

        assertEquals(2, source.loads)
        assertTrue(state.canChange)
    }

    @Test
    fun `the plan lapsing on a save locks Settings`() = runTest(main) {
        opened()
        source.answers += SettingsSave.PlanRequired
        viewModel.change(SettingsChange.Event(PushEvent.MENTIONED, on = true))
        viewModel.change(SettingsChange.Event(PushEvent.GOAL_COMPLETED, on = true))
        viewModel.open(SettingsDialog.STARTS)

        runCurrent()

        assertEquals(SettingsContent.PLAN_REQUIRED, state.content)
        assertNull(state.dialog)
        assertEquals(1, source.saves.size)
        assertEquals(emptyList<SettingsChange>(), state.pending)
    }

    @Test
    fun `the plan lapsing on a reload locks Settings and stops changes`() = runTest(main) {
        opened()
        source.loadAnswer = SettingsLoad.PlanRequired

        viewModel.start()
        runCurrent()
        viewModel.change(SettingsChange.Mode(NotifyMode.EVERY))
        runCurrent()

        assertEquals(SettingsContent.PLAN_REQUIRED, state.content)
        assertEquals(emptyList<SettingsChange>(), source.saves)
    }

    @Test
    fun `a read that set out before the plan lapsed never unlocks Settings`() = runTest(main) {
        opened()
        source.loadWaits = CompletableDeferred()
        viewModel.start()
        runCurrent()
        source.answers += SettingsSave.PlanRequired
        viewModel.change(SettingsChange.Event(PushEvent.MENTIONED, on = true))
        runCurrent()

        source.loadWaits?.complete(Unit)
        runCurrent()

        assertEquals(SettingsContent.PLAN_REQUIRED, state.content)
    }

    @Test
    fun `a plan bought back unlocks Settings on the next open`() = runTest(main) {
        opened()
        source.answers += SettingsSave.PlanRequired
        viewModel.change(SettingsChange.Event(PushEvent.MENTIONED, on = true))
        runCurrent()

        viewModel.start()
        runCurrent()

        assertEquals(SettingsContent.SETTINGS, state.content)
    }

    @Test
    fun `a person can sign out of a lapsed plan`() = runTest(main) {
        source.loadAnswer = SettingsLoad.PlanRequired
        opened()

        viewModel.open(SettingsDialog.SIGN_OUT)
        assertEquals(SettingsDialog.SIGN_OUT, state.dialog)
        signOut()

        assertEquals(FakeDevice.ONLINE_STEPS, device.steps)
    }

    @Test
    fun `the plan lapsing leaves the sign-out question open`() = runTest(main) {
        opened()
        viewModel.open(SettingsDialog.SIGN_OUT)
        source.loadAnswer = SettingsLoad.PlanRequired

        viewModel.start()
        runCurrent()

        assertEquals(SettingsDialog.SIGN_OUT, state.dialog)
    }

    @Test
    fun `Settings closes nothing and answers nothing while it signs out`() = runTest(main) {
        opened()
        device.revokeWaits = CompletableDeferred()

        signOut()
        viewModel.signOut()
        viewModel.open(SettingsDialog.SIGN_OUT)
        viewModel.start()
        runCurrent()

        assertFalse(state.canLeave)
        assertFalse(state.canSignOut)
        assertNull(state.dialog)
        assertEquals(DesignR.string.settings_signing_out, state.signOutLabel)
        assertEquals(1, source.loads)
        assertEquals(listOf("unregister"), device.steps)
    }

    @Test
    fun `a sign out drops the changes on their way`() = runTest(main) {
        opened()
        source.saveWaits = CompletableDeferred()
        viewModel.change(SettingsChange.Event(PushEvent.MENTIONED, on = true))
        viewModel.change(SettingsChange.Event(PushEvent.GOAL_COMPLETED, on = true))
        runCurrent()

        signOut()
        source.saveWaits?.complete(Unit)
        runCurrent()

        assertEquals(1, source.saves.size)
        assertEquals(DECISIONS_ONLY, state.settings)
    }

    @Test
    fun `tokens that would not go leave Settings open to try again`() = runTest(main) {
        device.clears = false
        opened()

        signOut()

        assertTrue(state.canSignOut)
        assertTrue(state.canLeave)
        assertEquals(DesignR.string.settings_sign_out, state.signOutLabel)
    }

    @Test
    fun `settings that answered during a sign out that failed are read again`() = runTest(main) {
        device.clears = false
        source.loadWaits = CompletableDeferred()
        device.revokeWaits = CompletableDeferred()
        opened()
        signOut()
        source.loadWaits?.complete(Unit)
        runCurrent()
        assertNull(state.settings)

        device.revokeWaits?.complete(Unit)
        runCurrent()

        assertEquals(DECISIONS_ONLY, state.settings)
        assertEquals(2, source.loads)
    }

    @Test
    fun `a read that fails after a sign out that failed offers Try again`() = runTest(main) {
        device.clears = false
        source.loadAnswer = SettingsLoad.Failed
        source.loadWaits = CompletableDeferred()
        device.revokeWaits = CompletableDeferred()
        opened()
        signOut()
        source.loadWaits?.complete(Unit)
        runCurrent()
        assertFalse(state.canRetry)

        device.revokeWaits?.complete(Unit)
        runCurrent()

        assertTrue(state.canRetry)
    }

    @Test
    fun `settings that show are not read again after a sign out that failed`() = runTest(main) {
        device.clears = false
        opened()

        signOut()

        assertEquals(DECISIONS_ONLY, state.settings)
        assertEquals(1, source.loads)
    }

    @Test
    fun `a sign out whose view model has gone still finishes`() = runTest(main) {
        val screen = ViewModelStore().apply { put("settings", viewModel) }
        opened()
        device.revokeWaits = CompletableDeferred()
        signOut()

        screen.clear()
        device.revokeWaits?.complete(Unit)
        runCurrent()

        assertEquals(FakeDevice.ONLINE_STEPS, device.steps)
    }

    @Test
    fun `a failed sign out says nothing to the next person`() = runTest(main) {
        val first = CompletableDeferred<Unit>()
        device.clears = false
        device.revokeWaits = first
        opened()
        signOut()
        viewModel.forget()
        device.revokeWaits = CompletableDeferred()
        opened()
        signOut()

        first.complete(Unit)
        runCurrent()

        assertEquals(1, device.steps.count { step -> step == "clear" })
        assertFalse(state.canSignOut)
    }

    @Test
    fun `leaving Settings still saves the change on its way`() = runTest(main) {
        opened()
        source.saveWaits = CompletableDeferred()
        viewModel.change(SettingsChange.Event(PushEvent.MENTIONED, on = true))
        viewModel.change(SettingsChange.Event(PushEvent.GOAL_COMPLETED, on = true))

        viewModel.close()
        source.saveWaits?.complete(Unit)
        runCurrent()

        assertEquals(DECISIONS_ONLY.on + PushEvent.MENTIONED + PushEvent.GOAL_COMPLETED, source.held.on)
    }

    @Test
    fun `leaving Settings closes its dialog and notice and stops following the connection`() = runTest(main) {
        opened()
        viewModel.change(SettingsChange.Start(LocalTime.of(7, 0)))
        viewModel.open(SettingsDialog.ENDS)

        viewModel.close()
        source.connected.value = false
        runCurrent()

        assertNull(state.dialog)
        assertNull(state.notice)
        assertTrue(state.online)
    }

    @Test
    fun `Settings opened again follows the connection again`() = runTest(main) {
        opened()
        viewModel.close()
        source.connected.value = false

        opened()

        assertFalse(state.online)
    }

    @Test
    fun `forgetting leaves nothing of the last person`() = runTest(main) {
        opened()
        viewModel.change(SettingsChange.Event(PushEvent.MENTIONED, on = true))

        viewModel.forget()
        runCurrent()

        assertEquals(SettingsUiState(), state)
        assertEquals(emptyList<SettingsChange>(), source.saves)
    }

    @Test
    fun `an answer that set out before a sign out is dropped`() = runTest(main) {
        source.loadWaits = CompletableDeferred()
        opened()

        viewModel.forget()
        source.loadWaits?.complete(Unit)
        runCurrent()

        assertNull(state.stored)
        assertEquals(false, source.shown)
    }

    @Test
    fun `forgetting at a launch that never signs in builds nothing`() = runTest(main) {
        viewModel.forget()

        assertEquals(0, built)
    }

    @Test
    fun `the saved person shows when the server gives none`() = runTest(main) {
        source.person = null
        source.keptPerson = SAM.copy(name = "Kept Sam")

        opened()

        assertEquals("Kept Sam", state.account?.name)
    }

    @Test
    fun `a person who already shows stays when the server gives none`() = runTest(main) {
        opened()
        source.person = null
        source.keptPerson = SAM.copy(name = "Kept Sam")

        viewModel.start()
        runCurrent()

        assertEquals(SAM, state.account)
    }

    @Test
    fun `a dialog that changes a setting stays closed while nothing can change`() = runTest(main) {
        source.connected.value = false
        opened()

        viewModel.open(SettingsDialog.STARTS)

        assertNull(state.dialog)
    }

    @Test
    fun `a dialog closes`() = runTest(main) {
        opened()
        viewModel.open(SettingsDialog.STARTS)
        assertEquals(SettingsDialog.STARTS, state.dialog)

        viewModel.closeDialog()

        assertNull(state.dialog)
    }

    private fun TestScope.opened() {
        viewModel.start()
        runCurrent()
    }

    private fun TestScope.signOut() {
        viewModel.signOut()
        runCurrent()
    }
}
