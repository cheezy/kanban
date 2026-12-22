package com.stridelikeaboss.feature.agents

import app.cash.turbine.test
import com.stridelikeaboss.core.data.CachedTargets
import com.stridelikeaboss.core.data.DecisionError
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.StatusTone
import com.stridelikeaboss.core.designsystem.component.TargetStatus
import dagger.Lazy
import java.time.LocalDate
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class TargetsViewModelTest {
    // One scheduler for Main and the test body, so runTest drives the view model's scope.
    private val main = StandardTestDispatcher()
    private val source = FakeTargets()
    private var made = 0
    private val viewModel = TargetsViewModel(
        Lazy {
            made += 1
            source
        }
    )

    private val state: TargetsUiState get() = viewModel.uiState.value

    @Before
    fun setMain() {
        Dispatchers.setMain(main)
    }

    @After
    fun resetMain() {
        Dispatchers.resetMain()
    }

    @Test
    fun `the source is built only once the tab starts`() = runTest(main) {
        testScheduler.advanceUntilIdle()
        assertEquals(0, made)

        start()
        assertTrue(made > 0)
    }

    @Test
    fun `shows the server's list in its order`() = runTest(main) {
        start()

        assertEquals(listOf(31, 32, 33, 34, 35), state.rows.map { row -> row.id })
        assertEquals(TargetsContent.LIST, state.content)
        assertEquals(Targets.fetchedAt, state.fetchedAt)
        assertEquals(5, state.count)
    }

    @Test
    fun `loading shows the skeleton and no count`() = runTest(main) {
        source.holdNext()
        start()

        assertEquals(TargetsContent.LOADING, state.content)
        assertNull(state.count)
    }

    @Test
    fun `no targets shows the empty state`() = runTest(main) {
        source.answer = { FakeTargets.Answer.List(emptyList(), Targets.fetchedAt) }
        start()

        assertEquals(TargetsContent.EMPTY, state.content)
        assertEquals(0, state.count)
    }

    @Test
    fun `shows the server's status as it comes`() = runTest(main) {
        start()

        assertEquals(
            listOf(TargetStatus.AtRisk, TargetStatus.OnTrack, TargetStatus.Missed, TargetStatus.Complete, null),
            state.rows.map { row -> row.status }
        )
        assertEquals(TargetPill(DesignR.string.target_status_at_risk, StatusTone.Doing), state.rows[0].pills[0])
    }

    @Test
    fun `a status this version does not know shows Unknown status`() = runTest(main) {
        start()

        assertEquals(listOf(TargetPill(DesignR.string.targets_status_unknown, StatusTone.Backlog)), state.rows[4].pills)
    }

    @Test
    fun `an archived target shows the Archived pill`() = runTest(main) {
        start()

        assertEquals(
            listOf(
                TargetPill(DesignR.string.target_status_complete, StatusTone.Done),
                TargetPill(DesignR.string.targets_archived, StatusTone.Backlog)
            ),
            state.rows[3].pills
        )
        assertEquals(1, state.rows[0].pills.size)
    }

    @Test
    fun `the heading counts targets at risk`() = runTest(main) {
        start()

        assertEquals(AgentsText.plural(DesignR.plurals.targets_at_risk, 1, 1), state.heading)
    }

    @Test
    fun `counts each status for the header`() = runTest(main) {
        start()

        assertEquals(
            listOf(
                TargetTile(TargetStatus.OnTrack, 1),
                TargetTile(TargetStatus.AtRisk, 1),
                TargetTile(TargetStatus.Missed, 1),
                TargetTile(TargetStatus.Complete, 1)
            ),
            state.tiles
        )
    }

    @Test
    fun `the tiles stand one to a row at the largest text`() = runTest(main) {
        start()

        assertEquals(1, state.tileRows(1f, PHONE).size)
        assertEquals(1, state.tileRows(1.3f, PHONE).size)
        assertEquals(4, state.tileRows(1.5f, PHONE).size)
    }

    @Test
    fun `the tiles stand two to a row in a column narrower than a phone`() = runTest(main) {
        start()

        assertEquals(listOf(2, 2), state.tileRows(1f, 319f).map { tiles -> tiles.size })
        assertEquals(listOf(4), state.tileRows(1f, 320f).map { tiles -> tiles.size })
    }

    @Test
    fun `the largest text keeps one tile to a row in a narrow column`() = runTest(main) {
        start()

        assertEquals(4, state.tileRows(2f, 224f).size)
    }

    @Test
    fun `rows open by can_open`() = runTest(main) {
        start()

        assertTrue(state.rows[0].opens)
        assertFalse(state.rows[1].opens)
    }

    @Test
    fun `a row without can_open opens only for its owner`() = runTest(main) {
        start()

        assertFalse(state.rows[2].opens)
        assertTrue(state.rows[3].opens)
    }

    @Test
    fun `opening a row that opens asks the shell for its Target screen`() = runTest(main) {
        start()

        viewModel.effects.test {
            viewModel.openTarget(state.rows[0])
            assertEquals(TargetsEffect.OpenTarget(31), awaitItem())
        }
    }

    @Test
    fun `a closed row opens nothing`() = runTest(main) {
        start()

        viewModel.effects.test {
            viewModel.openTarget(state.rows[1])
            testScheduler.advanceUntilIdle()
            expectNoEvents()
        }
    }

    @Test
    fun `a row keeps the server's calendar days`() = runTest(main) {
        start()

        assertEquals(
            AgentsText(
                DesignR.string.targets_due_estimate,
                listOf(CalendarDay(LocalDate.of(2026, 12, 15)), CalendarDay(LocalDate.of(2026, 12, 19)))
            ),
            state.rows[0].dates
        )
    }

    @Test
    fun `a target with no forecast shows its due date alone`() = runTest(main) {
        start()

        assertEquals(
            AgentsText(DesignR.string.targets_due, listOf(CalendarDay(LocalDate.of(2026, 11, 30)))),
            state.rows[2].dates
        )
    }

    @Test
    fun `the counts read the done tasks and the goals`() = runTest(main) {
        start()

        assertEquals(
            AgentsText(
                DesignR.string.review_parts,
                listOf(
                    AgentsText.plural(DesignR.plurals.target_task_progress, 20, 6, 20),
                    AgentsText.plural(DesignR.plurals.target_goal_count, 5, 5)
                )
            ),
            state.rows[0].counts
        )
        assertEquals(20, state.rows[0].progress.total)
        assertEquals(6, state.rows[0].progress.done)
    }

    @Test
    fun `pull to refresh replaces the cache`() = runTest(main) {
        start()
        val renamed = Targets.launch.copy(name = "Q1 launch, moved")
        val later = Targets.fetchedAt.plusSeconds(600)
        source.answer = { FakeTargets.Answer.List(listOf(renamed), later) }

        viewModel.refresh()
        assertTrue(state.refreshing)
        testScheduler.advanceUntilIdle()

        assertFalse(state.refreshing)
        assertEquals(listOf("Q1 launch, moved"), state.rows.map { row -> row.name })
        assertEquals(later, state.fetchedAt)
        assertEquals(2, source.loads)
    }

    @Test
    fun `a refresh that fails keeps the list and goes offline`() = runTest(main) {
        start()
        source.answer = { FakeTargets.Answer.Fail(DecisionError.UNREACHABLE) }

        viewModel.refresh()
        testScheduler.advanceUntilIdle()

        assertEquals(5, state.rows.size)
        assertEquals(Targets.fetchedAt, state.offlineSince)
        assertFalse(state.refreshing)
    }

    @Test
    fun `a failed first load shows the saved list offline`() = runTest(main) {
        val savedAt = Targets.fetchedAt.minusSeconds(3600)
        source.saved = CachedTargets(listOf(Targets.audit), savedAt)
        source.answer = { FakeTargets.Answer.Fail(DecisionError.UNREACHABLE) }

        start()

        assertEquals(listOf(33), state.rows.map { row -> row.id })
        assertEquals(savedAt, state.offlineSince)
    }

    @Test
    fun `a failed first load with nothing saved says so`() = runTest(main) {
        source.answer = { FakeTargets.Answer.Fail(DecisionError.UNREACHABLE) }

        start()

        assertEquals(TargetsContent.NOTHING_SAVED, state.content)
    }

    @Test
    fun `coming back online asks again`() = runTest(main) {
        start()
        source.network.value = false
        testScheduler.advanceUntilIdle()
        assertEquals(Targets.fetchedAt, state.offlineSince)

        source.network.value = true
        testScheduler.advanceUntilIdle()

        assertEquals(2, source.loads)
        assertNull(state.offlineSince)
    }

    @Test
    fun `an answer older than one shown is dropped`() = runTest(main) {
        val first = source.holdNext()
        viewModel.start()
        testScheduler.advanceUntilIdle()
        source.answer = { FakeTargets.Answer.List(listOf(Targets.billing), Targets.fetchedAt.plusSeconds(60)) }
        viewModel.refresh()
        testScheduler.advanceUntilIdle()

        first.complete(FakeTargets.Answer.List(Targets.all, Targets.fetchedAt))
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(32), state.rows.map { row -> row.id })
    }

    @Test
    fun `a sign-out drops what shows and a late answer`() = runTest(main) {
        val late = source.holdNext()
        viewModel.start()
        testScheduler.advanceUntilIdle()

        viewModel.forget()
        late.complete(FakeTargets.Answer.List(Targets.all, Targets.fetchedAt))
        testScheduler.advanceUntilIdle()

        assertEquals(TargetsUiState(), state)
    }

    @Test
    fun `a sign-out clears the list it showed`() = runTest(main) {
        start()
        assertEquals(Targets.all.size, state.rows.size)

        viewModel.forget()

        assertEquals(TargetsUiState(), state)
    }

    private fun kotlinx.coroutines.test.TestScope.start() {
        viewModel.start()
        testScheduler.advanceUntilIdle()
    }

    private companion object {
        /** A phone's list, less its padding. */
        const val PHONE = 379f
    }
}
