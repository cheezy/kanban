package com.stridelikeaboss.feature.agents

import app.cash.turbine.test
import com.stridelikeaboss.core.data.CachedTarget
import com.stridelikeaboss.core.data.TargetDetail
import com.stridelikeaboss.core.data.TargetRisk
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.StatusTone
import dagger.Lazy
import java.time.Instant
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class TargetViewModelTest {
    // One scheduler for Main and the test body, so runTest drives the view model's scope.
    private val main = StandardTestDispatcher()
    private val source = FakeTargetDetail()
    private var made = 0
    private val viewModel = TargetViewModel(
        Lazy {
            made += 1
            source
        }
    )

    private val state: TargetUiState get() = viewModel.uiState.value

    @Before
    fun setMain() {
        Dispatchers.setMain(main)
    }

    @After
    fun resetMain() {
        Dispatchers.resetMain()
    }

    @Test
    fun `shows the risk box for at-risk with stalled goals`() = runTest(main) {
        source.answer =
            { shown(TargetDetails.atRisk.copy(risk = TargetRisk(null, listOf(TargetDetails.stalledSeats)))) }
        open()

        val risk = state.target?.risk
        assertNull(risk?.slip)
        assertEquals(listOf("Claude"), risk?.stalled?.single()?.agents?.map { agent -> agent.name })
    }

    @Test
    fun `a missed target shows no box`() = runTest(main) {
        val missed = TargetDetails.atRisk.copy(target = TargetDetails.header.copy(status = "missed"))
        source.answer = { shown(missed) }
        open()

        assertEquals(TargetScreenContent.TARGET, state.content)
        assertNull(state.target?.risk)
    }

    @Test
    fun `an at-risk target with null risk shows no box`() = runTest(main) {
        source.answer = { shown(TargetDetails.atRisk.copy(risk = null)) }
        open()

        assertEquals(TargetScreenContent.TARGET, state.content)
        assertNull(state.target?.risk)
    }

    @Test
    fun `a viewer's detail shows and is cached`() = runTest(main) {
        val viewed = TargetDetails.atRisk.copy(target = TargetDetails.header.copy(owner = false))
        source.answer = { shown(viewed) }
        open()

        assertEquals(TargetScreenContent.TARGET, state.content)
        assertTrue(state.canOpenOnWeb)
        assertEquals(viewed, source.saved[TARGET]?.detail)
    }

    @Test
    fun `ownership moved while open keeps the detail`() = runTest(main) {
        open()
        val moved = TargetDetails.atRisk.copy(target = TargetDetails.header.copy(owner = false, name = "Handed over"))
        source.answer = { shown(moved) }
        refresh()

        assertEquals(TargetDetailContent.of(moved), state.target)
        assertTrue(state.canOpenOnWeb)
        assertEquals(moved, source.saved[TARGET]?.detail)
    }

    @Test
    fun `a target with no goals shows the empty line`() = runTest(main) {
        source.answer = { shown(TargetDetails.empty) }
        open()

        assertEquals(TargetScreenContent.TARGET, state.content)
        assertEquals(emptyList<TargetGoalContent>(), state.target?.goals)
        assertNull(state.target?.goalsSummary)
    }

    @Test
    fun `an archived target shows the Archived pill`() = runTest(main) {
        source.answer = { shown(TargetDetails.archived) }
        open()

        assertEquals(
            listOf(
                TargetPill(DesignR.string.target_status_complete, StatusTone.Done),
                TargetPill(DesignR.string.targets_archived, StatusTone.Backlog)
            ),
            state.target?.header?.pills
        )
    }

    @Test
    fun `the source is built only once a target opens`() = runTest(main) {
        testScheduler.advanceUntilIdle()
        assertEquals(0, made)

        open()
        assertTrue(made > 0)
    }

    @Test
    fun `loads, then shows the target with its fetch time`() = runTest(main) {
        viewModel.uiState.test {
            assertEquals(TargetUiState(), awaitItem())

            viewModel.open(TARGET)
            assertEquals(TargetScreenContent.LOADING, awaitItem().content)

            val loaded = awaitItem()
            assertEquals(TargetScreenContent.TARGET, loaded.content)
            assertEquals(TargetDetails.fetchedAt, loaded.fetchedAt)
            assertNull(loaded.offlineSince)
        }
    }

    @Test
    fun `a 404 clears the cache and shows not found`() = runTest(main) {
        save()
        source.answer = { FakeTargetDetail.Answer.Gone }
        open()

        assertEquals(TargetScreenContent.NOT_FOUND, state.content)
        assertNull(state.fetchedAt)
        assertFalse(state.canOpenOnWeb)
        assertNull(source.saved[TARGET])
    }

    @Test
    fun `board access removed while open clears the detail at the next refresh`() = runTest(main) {
        open()
        source.answer = { FakeTargetDetail.Answer.Gone }
        refresh()

        assertNull(state.target)
        assertEquals(TargetScreenContent.NOT_FOUND, state.content)
        assertNull(source.saved[TARGET])
    }

    @Test
    fun `a failure after a 404 never reads the cache`() = runTest(main) {
        source.answer = { FakeTargetDetail.Answer.Gone }
        open()
        save()
        source.answer = { FakeTargetDetail.Answer.Failed }
        refresh()

        assertEquals(TargetScreenContent.NOT_FOUND, state.content)
        assertNull(state.target)
        assertEquals(0, source.reads)
    }

    @Test
    fun `access given back shows the target again`() = runTest(main) {
        source.answer = { FakeTargetDetail.Answer.Gone }
        open()
        source.answer = { shown(TargetDetails.atRisk) }
        refresh()

        assertEquals(TargetScreenContent.TARGET, state.content)
        assertFalse(state.gone)
    }

    @Test
    fun `a 404 clears the detail while a newer request is on its way`() = runTest(main) {
        open()
        val older = source.holdNext()
        viewModel.start()
        testScheduler.runCurrent()
        source.holdNext()
        viewModel.start()
        testScheduler.runCurrent()

        older.complete(FakeTargetDetail.Answer.Gone)
        testScheduler.advanceUntilIdle()

        assertEquals(TargetScreenContent.NOT_FOUND, state.content)
    }

    @Test
    fun `a detail that set out before the 404 never shows after it`() = runTest(main) {
        open()
        val older = source.holdNext()
        viewModel.start()
        testScheduler.runCurrent()
        source.answer = { FakeTargetDetail.Answer.Gone }
        refresh()

        older.complete(shown(TargetDetails.atRisk))
        testScheduler.advanceUntilIdle()

        assertEquals(TargetScreenContent.NOT_FOUND, state.content)
        assertNull(source.saved[TARGET])
    }

    @Test
    fun `a 404 that lands while the cache is read keeps the copy off the screen`() = runTest(main) {
        save()
        val older = source.holdNext()
        open()
        val reading = CompletableDeferred<Unit>()
        source.savedGate = reading
        source.answer = { FakeTargetDetail.Answer.Failed }
        viewModel.start()
        testScheduler.runCurrent()

        older.complete(FakeTargetDetail.Answer.Gone)
        testScheduler.runCurrent()
        reading.complete(Unit)
        testScheduler.advanceUntilIdle()

        assertNull(state.target)
        assertEquals(TargetScreenContent.NOT_FOUND, state.content)
    }

    @Test
    fun `a failure shows the saved copy with its fetch time`() = runTest(main) {
        save()
        source.answer = { FakeTargetDetail.Answer.Failed }
        open()

        assertEquals(TargetDetailContent.of(TargetDetails.atRisk), state.target)
        assertEquals(SAVED_AT, state.offlineSince)
    }

    @Test
    fun `a failure with nothing saved says so`() = runTest(main) {
        source.answer = { FakeTargetDetail.Answer.Failed }
        open()

        assertEquals(TargetScreenContent.NOTHING_SAVED, state.content)
        assertFalse(state.canOpenOnWeb)
    }

    @Test
    fun `a failed refresh keeps what shows and marks it offline`() = runTest(main) {
        open()
        save()
        source.answer = { FakeTargetDetail.Answer.Failed }
        refresh()

        assertNotNull(state.target)
        assertEquals(TargetDetails.fetchedAt, state.offlineSince)
    }

    @Test
    fun `an answer that lands while the cache is read stays`() = runTest(main) {
        save()
        val older = source.holdNext()
        open()
        val reading = CompletableDeferred<Unit>()
        source.savedGate = reading
        source.answer = { FakeTargetDetail.Answer.Failed }
        viewModel.start()
        testScheduler.runCurrent()

        older.complete(shown(TargetDetails.archived))
        testScheduler.runCurrent()
        reading.complete(Unit)
        testScheduler.advanceUntilIdle()

        assertEquals(TargetDetailContent.of(TargetDetails.archived), state.target)
        assertEquals(TargetDetails.fetchedAt, state.fetchedAt)
    }

    @Test
    fun `losing the network names the fetch time`() = runTest(main) {
        open()
        source.network.value = false
        testScheduler.advanceUntilIdle()

        assertEquals(TargetDetails.fetchedAt, state.offlineSince)
    }

    @Test
    fun `coming back online asks again`() = runTest(main) {
        source.network.value = false
        source.answer = { FakeTargetDetail.Answer.Failed }
        open()
        source.answer = { shown(TargetDetails.atRisk) }
        source.network.value = true
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(TARGET, TARGET), source.asked)
        assertEquals(TargetScreenContent.TARGET, state.content)
        assertNull(state.offlineSince)
    }

    @Test
    fun `an older answer never replaces a newer one`() = runTest(main) {
        val older = source.holdNext()
        open()
        source.answer = { shown(TargetDetails.atRisk) }
        refresh()

        older.complete(shown(TargetDetails.archived))
        testScheduler.advanceUntilIdle()

        assertEquals(TargetDetailContent.of(TargetDetails.atRisk), state.target)
    }

    @Test
    fun `an older failure never marks a newer answer offline`() = runTest(main) {
        val older = source.holdNext()
        open()
        source.answer = { shown(TargetDetails.atRisk) }
        refresh()

        older.complete(FakeTargetDetail.Answer.Failed)
        testScheduler.advanceUntilIdle()

        assertNull(state.offlineSince)
    }

    @Test
    fun `opening another target drops the first one's answer`() = runTest(main) {
        val first = source.holdNext()
        open()
        source.holdNext()
        open(OTHER)

        first.complete(shown(TargetDetails.atRisk))
        testScheduler.advanceUntilIdle()

        assertEquals(OTHER, state.targetId)
        assertEquals(TargetScreenContent.LOADING, state.content)
    }

    @Test
    fun `a load asked for just before another target opens is dropped`() = runTest(main) {
        viewModel.open(TARGET)
        viewModel.open(OTHER)
        source.answer = {
            if (source.asked.last() == TARGET) shown(TargetDetails.atRisk) else FakeTargetDetail.Answer.Failed
        }
        testScheduler.advanceUntilIdle()

        assertEquals(TargetScreenContent.NOTHING_SAVED, state.content)
    }

    @Test
    fun `opening another target never shows the first one`() = runTest(main) {
        open()
        source.holdNext()
        open(OTHER)

        assertNull(state.target)
        assertEquals(TargetScreenContent.LOADING, state.content)
    }

    @Test
    fun `a saved copy read for the first target never shows on another`() = runTest(main) {
        save()
        val reading = CompletableDeferred<Unit>()
        source.savedGate = reading
        source.answer = { FakeTargetDetail.Answer.Failed }
        open()
        source.holdNext()
        open(OTHER)

        reading.complete(Unit)
        testScheduler.advanceUntilIdle()

        assertNull(state.target)
        assertEquals(TargetScreenContent.LOADING, state.content)
    }

    @Test
    fun `opening the same target twice loads once`() = runTest(main) {
        open()
        open()

        assertEquals(listOf(TARGET), source.asked)
    }

    @Test
    fun `coming back to a target shows it while it loads again`() = runTest(main) {
        open()
        viewModel.leave(TARGET, changingConfigurations = false)
        source.holdNext()
        open()

        assertEquals(listOf(TARGET, TARGET), source.asked)
        assertEquals(TargetScreenContent.TARGET, state.content)
    }

    @Test
    fun `coming back to a target the person lost shows not found`() = runTest(main) {
        open()
        viewModel.leave(TARGET, changingConfigurations = false)
        source.answer = { FakeTargetDetail.Answer.Gone }
        open()

        assertEquals(TargetScreenContent.NOT_FOUND, state.content)
    }

    @Test
    fun `a new configuration loads nothing again`() = runTest(main) {
        open()
        viewModel.leave(TARGET, changingConfigurations = true)
        open()

        assertEquals(listOf(TARGET), source.asked)
    }

    @Test
    fun `a return to the front loads the open target again`() = runTest(main) {
        open()
        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(TARGET, TARGET), source.asked)
    }

    @Test
    fun `a return to the front loads nothing once the screen went`() = runTest(main) {
        open()
        viewModel.leave(TARGET, changingConfigurations = false)
        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(TARGET), source.asked)
    }

    @Test
    fun `a target opened in another's place stays followed when the old screen goes`() = runTest(main) {
        open()
        viewModel.open(TARGET + 1)
        viewModel.leave(TARGET, changingConfigurations = false)
        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(TARGET, TARGET + 1, TARGET + 1), source.asked)
    }

    @Test
    fun `signing out clears the target and drops a late answer`() = runTest(main) {
        open()
        val late = source.holdNext()
        viewModel.start()
        testScheduler.runCurrent()
        viewModel.forget()
        late.complete(shown(TargetDetails.atRisk))
        testScheduler.advanceUntilIdle()

        assertEquals(TargetUiState(), state)
    }

    @Test
    fun `after signing out the network asks for nothing`() = runTest(main) {
        open()
        viewModel.forget()
        source.network.value = false
        testScheduler.advanceUntilIdle()
        source.network.value = true
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(TARGET), source.asked)
    }

    @Test
    fun `a pull shows refreshing until its answer`() = runTest(main) {
        open()
        val answer = source.holdNext()
        refresh()
        assertTrue(state.refreshing)

        answer.complete(shown(TargetDetails.atRisk))
        testScheduler.advanceUntilIdle()
        assertFalse(state.refreshing)
    }

    @Test
    fun `a second pull while one is out asks nothing`() = runTest(main) {
        open()
        source.holdNext()
        refresh()
        refresh()

        assertEquals(listOf(TARGET, TARGET), source.asked)
    }

    @Test
    fun `a goal, the web page and Show Goals are asked for once`() = runTest(main) {
        open()
        val goal = checkNotNull(state.target).goals.first()

        viewModel.effects.test {
            viewModel.openGoal(goal)
            assertEquals(TargetEffect.OpenGoal(512), awaitItem())
            viewModel.openOnWeb()
            assertEquals(TargetEffect.OpenOnWeb(TARGET), awaitItem())
            viewModel.showGoals()
            assertEquals(TargetEffect.ShowGoals, awaitItem())
        }
    }

    @Test
    fun `a target that can't be opened opens no web page`() = runTest(main) {
        source.answer = { FakeTargetDetail.Answer.Gone }
        open()

        viewModel.effects.test {
            viewModel.openOnWeb()
            testScheduler.advanceUntilIdle()
            expectNoEvents()
        }
    }

    @Test
    fun `the screen of another target shows a fresh state`() {
        val shown = TargetDetails.state(TargetDetails.atRisk)

        assertEquals(shown, shown.shownFor(TARGET))
        assertEquals(TargetUiState(targetId = OTHER), shown.shownFor(OTHER))
    }

    private fun TestScope.open(targetId: Int = TARGET) {
        viewModel.open(targetId)
        testScheduler.advanceUntilIdle()
    }

    private fun TestScope.refresh() {
        viewModel.refresh()
        testScheduler.advanceUntilIdle()
    }

    private fun save() {
        source.saved[TARGET] = CachedTarget(TargetDetails.atRisk, SAVED_AT)
    }

    private fun shown(detail: TargetDetail) = FakeTargetDetail.Answer.Shown(detail)

    private companion object {
        const val TARGET = 31
        const val OTHER = 32
        val SAVED_AT: Instant = Instant.parse("2026-12-16T09:00:00Z")
    }
}
