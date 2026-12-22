package com.stridelikeaboss.feature.settings.notify

import app.cash.turbine.test
import com.stridelikeaboss.core.data.NotificationChoice
import com.stridelikeaboss.core.data.NotifyMode
import com.stridelikeaboss.core.push.NotifyAnswer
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

/** Turn on notifications over fakes of the server, the device's answer, Android's permission and the push token. */
class NotifyPromptViewModelTest {
    // One scheduler for Main and the test body, so runTest drives the view model's scope.
    private val main = StandardTestDispatcher()
    private val settings = FakeNotificationSettings()
    private val push = FakePush()
    private val answers = FakeAnswers()
    private val access = FakeAccess()
    private var deviceZone = "Asia/Kolkata"

    /** Made at its first use, after Main is set, since it reads the answer as it starts. */
    private val viewModel by lazy { launchApp() }
    private val state: NotifyPromptUiState get() = viewModel.uiState.value

    @Before
    fun setMain() {
        Dispatchers.setMain(main)
    }

    @After
    fun resetMain() {
        Dispatchers.resetMain()
    }

    @Test
    fun `Decisions only is preselected`() = runTest(main) {
        settings.held = null
        opened()

        assertEquals(NotifyMode.DECISIONS, state.mode)
        assertEquals(listOf(true, false), state.options.map { option -> option.chosen })
    }

    @Test
    fun `Turn on asks permission then registers the token`() = runTest(main) {
        opened()
        viewModel.effects.test {
            viewModel.turnOn()
            assertEquals(NotifyEffect.ASK_PERMISSION, awaitItem())
        }
        assertEquals(0, settings.saves.size)

        viewModel.onPermission(granted = true)
        runCurrent()

        assertEquals(1, settings.saves.size)
        assertEquals(1, push.registers)
        assertEquals(NotifyAnswer.TURNED_ON, answers.kept)
        assertEquals(NotifyGate.ANSWERED, viewModel.gate.value)
    }

    @Test
    fun `Android 12 and below registers without asking`() = runTest(main) {
        access.asksPermission = false
        opened()
        viewModel.effects.test {
            viewModel.turnOn()
            runCurrent()
            expectNoEvents()
        }

        assertEquals(1, settings.saves.size)
        assertEquals(1, push.registers)
        assertEquals(NotifyAnswer.TURNED_ON, answers.kept)
    }

    @Test
    fun `denied permission saves settings without a token`() = runTest(main) {
        opened()
        viewModel.choose(NotifyMode.DECISIONS)
        turnOn(granted = false)

        assertEquals(NotificationChoice(NotifyMode.DECISIONS, false, null), settings.saves.single())
        assertEquals(0, push.registers)
        assertEquals(NotifyGate.ANSWERED, viewModel.gate.value)
    }

    @Test
    fun `a denied Turn on is never asked again on launch`() = runTest(main) {
        opened()
        turnOn(granted = false)

        assertEquals(NotifyAnswer.TURNED_ON, answers.kept)
        assertEquals(NotifyGate.ANSWERED, relaunched().gate.value)
    }

    @Test
    fun `a denial Android gives at once without a dialog saves without a token`() = runTest(main) {
        opened()
        viewModel.turnOn()
        viewModel.onPermission(granted = false)
        runCurrent()

        assertEquals(1, settings.saves.size)
        assertEquals(0, push.registers)
        assertFalse(state.saveFailed)
        assertEquals(NotifyGate.ANSWERED, viewModel.gate.value)
    }

    @Test
    fun `a denied Turn on whose save fails asks for the permission again on the next press`() = runTest(main) {
        opened()
        settings.accepts = false
        turnOn(granted = false)
        settings.accepts = true
        turnOn(granted = false)

        assertEquals(2, settings.saves.size)
        assertEquals(0, push.registers)
        assertEquals(NotifyGate.ANSWERED, viewModel.gate.value)
    }

    @Test
    fun `notifications off in Android settings on Android 12 saves settings without a token`() = runTest(main) {
        access.asksPermission = false
        access.on = false
        opened()
        viewModel.turnOn()
        runCurrent()

        assertEquals(1, settings.saves.size)
        assertEquals(0, push.registers)
        assertEquals(NotifyAnswer.TURNED_ON, answers.kept)
    }

    @Test
    fun `Not now never asks again on launch`() = runTest(main) {
        opened()
        viewModel.notNow()
        runCurrent()

        assertEquals(NotifyAnswer.NOT_NOW, answers.kept)
        assertEquals(NotifyGate.ANSWERED, relaunched().gate.value)
    }

    @Test
    fun `Not now saves nothing and registers nothing`() = runTest(main) {
        opened()
        viewModel.choose(NotifyMode.DECISIONS)
        viewModel.setQuietHours(true)
        viewModel.notNow()
        runCurrent()

        assertEquals(NotifyGate.ANSWERED, viewModel.gate.value)
        assertEquals(0, settings.saves.size)
        assertEquals(1, settings.loads)
        assertEquals(0, push.registers + push.others)
    }

    @Test
    fun `quiet hours show in the server's zone`() = runTest(main) {
        opened()

        assertEquals(QuietHours(LocalTime.of(21, 30), LocalTime.of(6, 15), "America/New_York"), state.quietHours)
    }

    @Test
    fun `quiet hours show in the device's zone only when the server holds none`() = runTest(main) {
        settings.held = HELD.copy(timeZone = null)
        opened()

        assertEquals(QuietHours(LocalTime.of(21, 30), LocalTime.of(6, 15), "Asia/Kolkata"), state.quietHours)
    }

    @Test
    fun `quiet hours show from ten to seven in the device's zone before the server answers`() = runTest(main) {
        settings.loadWaits = CompletableDeferred()
        opened()

        assertEquals(QuietHours(LocalTime.of(22, 0), LocalTime.of(7, 0), "Asia/Kolkata"), state.quietHours)
        assertTrue(state.quietHoursOn)
    }

    @Test
    fun `time_zone is sent only when the server holds none`() = runTest(main) {
        settings.held = HELD.copy(timeZone = null)
        opened()
        turnOn(granted = true)

        assertEquals("Asia/Kolkata", settings.saves.single().timeZone)
    }

    @Test
    fun `a zone the server holds is not sent back`() = runTest(main) {
        opened()
        turnOn(granted = true)

        assertNull(settings.saves.single().timeZone)
    }

    @Test
    fun `a zone the server got between the two reads is not overwritten`() = runTest(main) {
        settings.held = HELD.copy(timeZone = null)
        opened()
        settings.held = HELD.copy(timeZone = "Europe/Paris")
        turnOn(granted = true)

        assertNull(settings.saves.single().timeZone)
    }

    @Test
    fun `the device's zone is read again at the save`() = runTest(main) {
        settings.held = HELD.copy(timeZone = null)
        opened()
        deviceZone = "Asia/Kathmandu"
        turnOn(granted = true)

        assertEquals("Asia/Kathmandu", settings.saves.single().timeZone)
    }

    @Test
    fun `a failed save keeps the prompt and shows the notice`() = runTest(main) {
        settings.accepts = false
        opened()
        turnOn(granted = true)

        assertTrue(state.saveFailed)
        assertTrue(state.canAnswer)
        assertEquals(NotifyGate.ASK, viewModel.gate.value)
        assertNull(answers.kept)
        assertEquals(0, push.registers)
    }

    @Test
    fun `a failed save keeps the choices that were made`() = runTest(main) {
        settings.accepts = false
        opened()
        viewModel.choose(NotifyMode.DECISIONS)
        viewModel.setQuietHours(true)
        turnOn(granted = true)

        assertEquals(NotifyMode.DECISIONS, state.mode)
        assertTrue(state.quietHoursOn)
    }

    @Test
    fun `a failed read before the save keeps the prompt and saves nothing`() = runTest(main) {
        opened()
        settings.held = null
        turnOn(granted = true)

        assertTrue(state.saveFailed)
        assertEquals(0, settings.saves.size)
        assertEquals(0, push.registers)
        assertEquals(NotifyGate.ASK, viewModel.gate.value)
    }

    @Test
    fun `a second try after a failed save closes the prompt and registers`() = runTest(main) {
        settings.accepts = false
        opened()
        turnOn(granted = true)
        settings.accepts = true
        viewModel.turnOn()
        assertFalse(state.saveFailed)
        viewModel.onPermission(granted = true)
        runCurrent()

        assertEquals(NotifyGate.ANSWERED, viewModel.gate.value)
        assertEquals(1, push.registers)
    }

    @Test
    fun `closing the notice takes it away`() = runTest(main) {
        settings.accepts = false
        opened()
        turnOn(granted = true)
        viewModel.dismissNotice()

        assertFalse(state.saveFailed)
        assertEquals(NotifyGate.ASK, viewModel.gate.value)
    }

    @Test
    fun `the server's settings replace the defaults`() = runTest(main) {
        opened()

        assertEquals(NotifyMode.EVERY, state.mode)
        assertFalse(state.quietHoursOn)
    }

    @Test
    fun `a choice made before the server answers is kept`() = runTest(main) {
        val answer = CompletableDeferred<Unit>()
        settings.loadWaits = answer
        opened()
        viewModel.choose(NotifyMode.DECISIONS)
        viewModel.setQuietHours(true)
        answer.complete(Unit)
        runCurrent()

        assertEquals(NotifyMode.DECISIONS, state.mode)
        assertTrue(state.quietHoursOn)
        assertEquals("America/New_York", state.quietHours.zone)
    }

    @Test
    fun `a failed first read keeps the defaults and shows no notice`() = runTest(main) {
        settings.held = null
        opened()

        assertTrue(state.quietHoursOn)
        assertEquals("Asia/Kolkata", state.quietHours.zone)
        assertFalse(state.saveFailed)
        assertTrue(state.canAnswer)
    }

    @Test
    fun `what showed at the press is what is saved`() = runTest(main) {
        settings.held = null
        opened()
        settings.held = HELD
        turnOn(granted = true)

        assertEquals(NotificationChoice(NotifyMode.DECISIONS, true, null), settings.saves.single())
    }

    @Test
    fun `no token is asked for until the save lands`() = runTest(main) {
        val landed = CompletableDeferred<Unit>()
        settings.saveWaits = landed
        opened()
        turnOn(granted = true)
        assertEquals(0, push.registers)
        assertNull(answers.kept)

        landed.complete(Unit)
        runCurrent()
        assertEquals(1, push.registers)
    }

    @Test
    fun `a press while saving does nothing`() = runTest(main) {
        settings.saveWaits = CompletableDeferred()
        opened()
        turnOn(granted = true)
        viewModel.turnOn()
        viewModel.notNow()
        viewModel.choose(NotifyMode.DECISIONS)
        viewModel.setQuietHours(true)
        runCurrent()

        assertFalse(state.canAnswer)
        assertEquals(1, settings.saves.size)
        assertNull(answers.kept)
        assertEquals(NotifyMode.EVERY, state.mode)
        assertFalse(state.quietHoursOn)
    }

    @Test
    fun `a press while Android asks does nothing`() = runTest(main) {
        opened()
        viewModel.effects.test {
            viewModel.turnOn()
            awaitItem()
            viewModel.turnOn()
            viewModel.notNow()
            runCurrent()
            expectNoEvents()
        }

        assertNull(answers.kept)
        assertEquals(NotifyGate.ASK, viewModel.gate.value)
    }

    @Test
    fun `a permission answer nobody asked for is ignored`() = runTest(main) {
        opened()
        viewModel.onPermission(granted = true)
        runCurrent()

        assertEquals(0, settings.saves.size)
        assertEquals(0, push.registers)
        assertEquals(NotifyGate.ASK, viewModel.gate.value)
    }

    @Test
    fun `opening again after a rotation loads nothing`() = runTest(main) {
        opened()
        viewModel.open()
        runCurrent()

        assertEquals(1, settings.loads)
    }

    @Test
    fun `the gate reads first and then asks`() = runTest(main) {
        viewModel.gate.test {
            assertEquals(NotifyGate.READING, awaitItem())
            assertEquals(NotifyGate.ASK, awaitItem())
            expectNoEvents()
        }
    }

    @Test
    fun `an unreadable answer shows the shell and not the prompt`() = runTest(main) {
        answers.readable = false
        viewModel.gate.test {
            assertEquals(NotifyGate.READING, awaitItem())
            assertEquals(NotifyGate.ANSWERED, awaitItem())
            expectNoEvents()
        }
        answers.readable = true

        assertEquals(NotifyGate.ASK, relaunched().gate.value)
    }

    @Test
    fun `a Not now that cannot be kept still closes the prompt`() = runTest(main) {
        answers.writable = false
        opened()
        viewModel.notNow()
        runCurrent()

        assertEquals(NotifyGate.ANSWERED, viewModel.gate.value)
    }

    @Test
    fun `a Turn on that cannot be kept still closes the prompt and registers`() = runTest(main) {
        answers.writable = false
        opened()
        turnOn(granted = true)

        assertEquals(NotifyGate.ANSWERED, viewModel.gate.value)
        assertEquals(1, push.registers)
    }

    @Test
    fun `a sign-out drops a save on its way`() = runTest(main) {
        val landed = CompletableDeferred<Unit>()
        settings.saveWaits = landed
        opened()
        turnOn(granted = true)
        viewModel.forget()
        landed.complete(Unit)
        runCurrent()

        assertEquals(0, push.registers)
        assertNull(answers.kept)
        assertEquals(NotifyGate.ASK, viewModel.gate.value)
        assertTrue(state.canAnswer)
    }

    @Test
    fun `a sign-out during the read before the save sends nothing`() = runTest(main) {
        opened()
        val answer = CompletableDeferred<Unit>()
        settings.loadWaits = answer
        turnOn(granted = true)
        viewModel.forget()
        answer.complete(Unit)
        runCurrent()

        assertEquals(0, settings.saves.size)
        assertNull(state.held)
        assertFalse(state.saveFailed)
    }

    @Test
    fun `a sign-out drops the first read on its way and the next person reads their own`() = runTest(main) {
        val answer = CompletableDeferred<Unit>()
        settings.loadWaits = answer
        opened()
        viewModel.forget()
        answer.complete(Unit)
        runCurrent()
        assertNull(state.held)

        viewModel.open()
        runCurrent()
        assertEquals(HELD, state.held)
    }

    @Test
    fun `a sign-out forgets the choices and ignores the permission answer after it`() = runTest(main) {
        opened()
        viewModel.setQuietHours(true)
        viewModel.turnOn()
        viewModel.forget()
        viewModel.onPermission(granted = true)
        runCurrent()

        assertEquals(NotifyPromptUiState(deviceZone = "Asia/Kolkata"), state)
        assertEquals(0, settings.saves.size)
    }

    @Test
    fun `signing out and back in keeps Not now`() = runTest(main) {
        opened()
        viewModel.notNow()
        runCurrent()
        viewModel.forget()
        viewModel.start()
        runCurrent()

        assertEquals(NotifyGate.ANSWERED, viewModel.gate.value)
        assertEquals(NotifyAnswer.NOT_NOW, answers.kept)
    }

    @Test
    fun `signing out and back in after a restart keeps Turn on`() = runTest(main) {
        opened()
        turnOn(granted = true)
        val next = relaunched()
        next.forget()
        runCurrent()

        assertEquals(NotifyGate.ANSWERED, next.gate.value)
        assertEquals(NotifyAnswer.TURNED_ON, answers.kept)
    }

    @Test
    fun `a start registers and shows no prompt`() = runTest(main) {
        answers.kept = NotifyAnswer.TURNED_ON
        viewModel.start()
        runCurrent()

        assertEquals(1, push.registers)
        assertEquals(0, settings.loads)
        assertEquals(NotifyGate.ANSWERED, viewModel.gate.value)
    }

    @Test
    fun `a prompt put aside for a route closes, keeps no answer and is asked again on the next launch`() =
        runTest(main) {
            opened()

            viewModel.putAside()
            runCurrent()

            assertEquals(NotifyGate.ANSWERED, viewModel.gate.value)
            assertNull(answers.kept)
            assertEquals(0, settings.saves.size)
            assertEquals(NotifyGate.ASK, relaunched().gate.value)
        }

    @Test
    fun `a prompt whose answer is on its way is not put aside`() = runTest(main) {
        settings.saveWaits = CompletableDeferred()
        opened()
        turnOn(granted = true)

        viewModel.putAside()
        runCurrent()

        assertEquals(NotifyGate.ASK, viewModel.gate.value)
    }

    @Test
    fun `a prompt whose permission Android still asks for is not put aside`() = runTest(main) {
        opened()
        viewModel.turnOn()

        viewModel.putAside()
        runCurrent()

        assertEquals(NotifyGate.ASK, viewModel.gate.value)
    }

    @Test
    fun `putting aside before the answer is read leaves the prompt to come`() = runTest(main) {
        viewModel.putAside()
        assertEquals(NotifyGate.READING, viewModel.gate.value)
        runCurrent()

        assertEquals(NotifyGate.ASK, viewModel.gate.value)
    }

    private fun launchApp() = NotifyPromptViewModel(
        Lazy {
            NotifyServices(settings, push, answers, access) { deviceZone }
        }
    )

    /** The app started again over the same device: a new view model reads the kept answer. */
    private fun TestScope.relaunched(): NotifyPromptViewModel = launchApp().also { runCurrent() }

    private fun TestScope.opened() {
        viewModel.open()
        runCurrent()
    }

    private fun TestScope.turnOn(granted: Boolean) {
        viewModel.turnOn()
        viewModel.onPermission(granted)
        runCurrent()
    }
}
