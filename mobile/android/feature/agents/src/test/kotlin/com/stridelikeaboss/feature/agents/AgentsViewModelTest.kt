package com.stridelikeaboss.feature.agents

import androidx.lifecycle.SavedStateHandle
import app.cash.turbine.test
import com.stridelikeaboss.core.data.AgentRoster
import com.stridelikeaboss.core.data.AgentStatus
import com.stridelikeaboss.core.data.CachedRoster
import com.stridelikeaboss.core.data.DecisionError
import com.stridelikeaboss.core.designsystem.R as DesignR
import dagger.Lazy
import java.time.Clock
import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import java.time.ZoneOffset
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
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
class AgentsViewModelTest {
    // One scheduler for Main and the test body, so runTest drives the view model's scope.
    private val main = StandardTestDispatcher()
    private val source = FakeAgents()
    private val saved = SavedStateHandle()
    private var made = 0
    private val viewModel = viewModel(saved)

    private val state: AgentsUiState get() = viewModel.uiState.value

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
        viewModel.select(AgentsSide.GOALS)
        testScheduler.advanceUntilIdle()
        assertEquals(0, made)

        viewModel.start()
        testScheduler.advanceUntilIdle()
        assertTrue(made > 0)
    }

    @Test
    fun `maps each agent to its status chip`() = runTest(main) {
        val hour = Agents.now.minus(Duration.ofMinutes(60))
        val stuckAnHour = Agents.cursor.copy(name = "Stuck an hour", lastActiveAt = hour)
        val workingAnHour = Agents.claude.copy(name = "Working an hour", lastActiveAt = hour)
        val agents =
            listOf(Agents.claude, Agents.codex, Agents.cursor, Agents.aider, Agents.fresh, stuckAnHour, workingAnHour)
        answer(AgentRoster(agents, listOf(Agents.export)))

        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertEquals(
            listOf(
                AgentChip.DOING,
                AgentChip.REVIEW,
                AgentChip.STUCK,
                AgentChip.DORMANT,
                AgentChip.IDLE,
                AgentChip.STUCK,
                AgentChip.DOING
            ),
            state.rows.map { row -> row.chip }
        )
        assertEquals(agents.map { agent -> agent.name }, state.rows.map { row -> row.name })
        assertEquals(listOf("G512"), state.goals.map { goal -> goal.content.identifier })
        assertEquals(AgentsContent.ROSTER, state.content)
    }

    @Test
    fun `a stuck agent that is idle still reads as Stuck`() = runTest(main) {
        answer(AgentRoster(listOf(Agents.aider.copy(stuck = true, status = AgentStatus.IDLE)), emptyList()))

        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(AgentChip.STUCK), state.rows.map { row -> row.chip })
    }

    @Test
    fun `a live update moves an agent to Idle`() = runTest(main) {
        val gate = source.holdNext()
        viewModel.start()
        testScheduler.advanceUntilIdle()

        val idle = Agents.claude.copy(status = AgentStatus.IDLE, currentTask = null)
        source.pushes.emit(Agents.roster.copy(agents = listOf(idle) + Agents.roster.agents.drop(1)))
        testScheduler.advanceUntilIdle()
        // The load that set out before the push answers late, with Claude still working.
        gate.complete(FakeAgents.Answer.Roster(Agents.roster, Agents.now))
        testScheduler.advanceUntilIdle()

        assertEquals(AgentChip.IDLE, state.rows.first().chip)
        assertNull(state.rows.first().summary)
        assertEquals(listOf(false), source.shown)
    }

    @Test
    fun `no agents shows the empty state`() = runTest(main) {
        answer(AgentRoster(emptyList(), emptyList()))

        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertEquals(AgentsContent.EMPTY, state.content)
        assertFalse(state.showsWorkingNow)
        assertFalse(state.showsGoals)
    }

    @Test
    fun `goals alone show the roster without Working now`() = runTest(main) {
        answer(AgentRoster(emptyList(), listOf(Agents.export)))

        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertEquals(AgentsContent.ROSTER, state.content)
        assertFalse(state.showsWorkingNow)
        assertTrue(state.showsGoals)
    }

    @Test
    fun `nothing shows while the first answer is on its way`() = runTest(main) {
        source.holdNext()

        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertEquals(AgentsContent.LOADING, state.content)
        assertFalse(state.isLive)
    }

    @Test
    fun `a goal with a failed hook shows Hook failed`() = runTest(main) {
        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(false, true), state.goals.map { goal -> goal.content.hookFailed })
    }

    @Test
    fun `a goal counts its tasks in Review as waiting on you`() = runTest(main) {
        viewModel.start()
        testScheduler.advanceUntilIdle()

        val export = state.goals.first().content
        assertEquals(1, export.waitingOnYou)
        assertEquals(9, export.progress.total)
        assertEquals(4, export.progress.done)
        assertEquals(2, export.progress.doing)
    }

    @Test
    fun `tapping a goal opens Goal status`() = runTest(main) {
        viewModel.start()
        testScheduler.advanceUntilIdle()

        viewModel.effects.test {
            viewModel.openGoal(state.goals.first { card -> card.content.identifier == "G509" }.content)
            assertEquals(AgentsEffect.OpenGoal(4791), awaitItem())
        }
    }

    @Test
    fun `a goal that is not shown opens nothing`() = runTest(main) {
        viewModel.start()
        testScheduler.advanceUntilIdle()

        viewModel.effects.test {
            viewModel.openGoal(state.goals.first().content.copy())
            testScheduler.advanceUntilIdle()
            expectNoEvents()
        }
    }

    @Test
    fun `Last active counts on at the next minute while the screen shows`() = runTest(main) {
        val counting = viewModel(saved, schedulerClock())
        counting.start()
        testScheduler.advanceUntilIdle()
        backgroundScope.launch { counting.countMinutes() }

        testScheduler.advanceTimeBy(MINUTE)
        testScheduler.runCurrent()

        val claude = counting.uiState.value.rows.first { row -> row.name == Agents.claude.name }
        val later = RelativeTime(requireNotNull(Agents.claude.lastActiveAt), Agents.now.plusMillis(MINUTE))
        assertEquals(AgentsText(DesignR.string.agent_last_active, listOf(later)), claude.activity)
    }

    @Test
    fun `a minute after Sign in shows no rows again`() = runTest(main) {
        val counting = viewModel(saved, schedulerClock())
        counting.start()
        testScheduler.advanceUntilIdle()
        backgroundScope.launch { counting.countMinutes() }

        counting.forget()
        testScheduler.advanceTimeBy(MINUTE)
        testScheduler.runCurrent()

        assertEquals(emptyList<AgentRowContent>(), counting.uiState.value.rows)
    }

    @Test
    fun `the switch keeps its side after the activity is recreated`() = runTest(main) {
        viewModel.select(AgentsSide.TARGETS)

        val recreated = viewModel(saved)

        assertEquals(AgentsSide.TARGETS, recreated.uiState.value.side)
    }

    @Test
    fun `a waiting agent's push puts the switch on Agents, kept after the activity is recreated`() = runTest(main) {
        viewModel.select(AgentsSide.TARGETS)

        viewModel.selectAgents()

        assertEquals(AgentsSide.AGENTS, state.side)
        assertEquals(AgentsSide.AGENTS, viewModel(saved).uiState.value.side)
    }

    @Test
    fun `Show Goals from a target puts the switch on Goals, kept after the activity is recreated`() = runTest(main) {
        viewModel.select(AgentsSide.TARGETS)

        viewModel.selectGoals()

        assertEquals(AgentsSide.GOALS, state.side)
        assertEquals(AgentsSide.GOALS, viewModel(saved).uiState.value.side)
    }

    @Test
    fun `a link to a target that is gone puts the switch on Targets, kept after the activity is recreated`() =
        runTest(main) {
            viewModel.select(AgentsSide.GOALS)

            viewModel.selectTargets()

            assertEquals(AgentsSide.TARGETS, state.side)
            assertEquals(AgentsSide.TARGETS, viewModel(saved).uiState.value.side)
        }

    @Test
    fun `the switch keeps its side after process death`() = runTest(main) {
        val restored = viewModel(SavedStateHandle(mapOf("agents.side" to "GOALS")))

        assertEquals(AgentsSide.GOALS, restored.uiState.value.side)
    }

    @Test
    fun `a saved side this build does not know opens Agents`() = runTest(main) {
        val restored = viewModel(SavedStateHandle(mapOf("agents.side" to "LEADERBOARD")))

        assertEquals(AgentsSide.AGENTS, restored.uiState.value.side)
    }

    @Test
    fun `the chip of the chosen side is the selected one`() = runTest(main) {
        viewModel.select(AgentsSide.TARGETS)

        assertEquals(listOf(false, true, false), state.chips(null, null).map { chip -> chip.selected })
    }

    @Test
    fun `the Targets and Goals chips count what they are given`() = runTest(main) {
        assertEquals(listOf(null, 5, 14), state.chips(5, 14).map { chip -> chip.count })
    }

    @Test
    fun `a chip shows no count before its side answered`() = runTest(main) {
        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(null, null, null), state.chips(null, null).map { chip -> chip.count })
    }

    @Test
    fun `the banner names no time on Agents while the roster is live`() = runTest(main) {
        assertNull(state.bannerSince(TARGETS_FETCHED, GOALS_FETCHED))
    }

    @Test
    fun `the banner names the targets' fetch time on Targets`() = runTest(main) {
        viewModel.select(AgentsSide.TARGETS)

        assertEquals(TARGETS_FETCHED, state.bannerSince(TARGETS_FETCHED, GOALS_FETCHED))
    }

    @Test
    fun `the banner names the goals' fetch time on Goals`() = runTest(main) {
        viewModel.select(AgentsSide.GOALS)

        assertEquals(GOALS_FETCHED, state.bannerSince(TARGETS_FETCHED, GOALS_FETCHED))
    }

    @Test
    fun `Agents neither pulls nor shows another side's refresh`() = runTest(main) {
        assertFalse(state.pullsToRefresh)
        assertFalse(state.isRefreshing(targets = true, goals = true))
    }

    @Test
    fun `Targets pulls and shows its own refresh alone`() = runTest(main) {
        viewModel.select(AgentsSide.TARGETS)

        assertTrue(state.pullsToRefresh)
        assertTrue(state.isRefreshing(targets = true, goals = false))
        assertFalse(state.isRefreshing(targets = false, goals = true))
    }

    @Test
    fun `Goals pulls and shows its own refresh alone`() = runTest(main) {
        viewModel.select(AgentsSide.GOALS)

        assertTrue(state.pullsToRefresh)
        assertTrue(state.isRefreshing(targets = false, goals = true))
        assertFalse(state.isRefreshing(targets = true, goals = false))
    }

    @Test
    fun `shows last active from last_active_at`() = runTest(main) {
        val ahead = Agents.codex.copy(lastActiveAt = Agents.now.plus(Duration.ofMinutes(5)))
        answer(AgentRoster(listOf(Agents.claude, Agents.fresh, ahead), emptyList()))

        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertEquals(
            listOf(
                AgentsText(
                    DesignR.string.agent_last_active,
                    listOf(RelativeTime(Agents.now.minus(Duration.ofMinutes(4)), Agents.now))
                ),
                AgentsText(DesignR.string.agent_no_activity),
                AgentsText(DesignR.string.agent_last_active, listOf(RelativeTime(Agents.now, Agents.now)))
            ),
            state.rows.map { row -> row.activity }
        )
    }

    @Test
    fun `an idle row opens nothing`() = runTest(main) {
        answer(AgentRoster(listOf(Agents.fresh, Agents.codex, Agents.claude), emptyList()))

        viewModel.start()
        testScheduler.advanceUntilIdle()

        val (idle, waiting, working) = state.rows
        assertNull(idle.summary)
        assertNull(idle.identifier)
        assertFalse(idle.isBusy)
        assertEquals(AgentsText(DesignR.string.agent_waiting_review), waiting.summary)
        assertEquals(AgentsText(DesignR.string.agent_on_task, listOf("W2711", "Export board to CSV")), working.summary)
        assertEquals("W2711", working.identifier)
    }

    @Test
    fun `two agents with one name keep apart by owner`() = runTest(main) {
        answer(AgentRoster(listOf(Agents.claude, Agents.claude.copy(ownerId = null)), emptyList()))

        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertEquals(listOf("12/Claude Opus 4.6", "-/Claude Opus 4.6"), state.rows.map { row -> row.id })
    }

    @Test
    fun `the Live marker shows while current`() = runTest(main) {
        viewModel.start()
        testScheduler.advanceUntilIdle()
        assertTrue(state.isLive)

        source.network.value = false
        testScheduler.advanceUntilIdle()
        assertFalse(state.isLive)
        assertEquals(Agents.now, state.offlineSince)

        source.network.value = true
        testScheduler.advanceUntilIdle()
        assertTrue(state.isLive)
        assertEquals(2, source.loads)
    }

    @Test
    fun `a failed reload keeps the roster and takes the Live marker away`() = runTest(main) {
        viewModel.start()
        testScheduler.advanceUntilIdle()

        answerFailure()
        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertEquals(4, state.rows.size)
        assertFalse(state.isLive)
        assertTrue(state.isOffline)
    }

    @Test
    fun `offline shows the saved roster with its fetch time`() = runTest(main) {
        val fetchedAt = Agents.now.minus(Duration.ofHours(3))
        source.saved = CachedRoster(AgentRoster(listOf(Agents.codex), emptyList()), fetchedAt)
        answerFailure()

        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertEquals(listOf("Codex"), state.rows.map { row -> row.name })
        assertEquals(fetchedAt, state.offlineSince)
        assertFalse(state.isLive)
    }

    @Test
    fun `offline with nothing saved says so`() = runTest(main) {
        answerFailure()

        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertEquals(AgentsContent.NOTHING_SAVED, state.content)
    }

    @Test
    fun `a reconnect loads again`() = runTest(main) {
        viewModel.start()
        testScheduler.advanceUntilIdle()

        source.reconnected.emit(Unit)
        testScheduler.advanceUntilIdle()

        assertEquals(2, source.loads)
    }

    @Test
    fun `a sign-out drops a late answer and the side`() = runTest(main) {
        val gate = source.holdNext()
        viewModel.select(AgentsSide.GOALS)
        viewModel.start()
        testScheduler.advanceUntilIdle()

        viewModel.forget()
        gate.complete(FakeAgents.Answer.Roster(Agents.roster, Agents.now))
        testScheduler.advanceUntilIdle()

        assertEquals(AgentsUiState(), state)
        assertEquals(listOf(false), source.shown)
        assertEquals(AgentsSide.AGENTS, viewModel(saved).uiState.value.side)
    }

    @Test
    fun `counts busy agents for the heading`() = runTest(main) {
        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertEquals(AgentsText.plural(DesignR.plurals.agents_busy_count, 4, "3", 4), state.busySummary)
        assertEquals(AgentsText.plural(DesignR.plurals.agents_goals_open, 2, 2), state.goalsHeading)
    }

    @Test
    fun `two boards' goals with one identifier open their own ids`() = runTest(main) {
        val otherBoards = Agents.export.copy(id = 9001)
        answer(AgentRoster(listOf(Agents.claude), listOf(Agents.export, otherBoards)))
        viewModel.start()
        testScheduler.advanceUntilIdle()

        viewModel.effects.test {
            viewModel.openGoal(state.goals[1].content)
            assertEquals(AgentsEffect.OpenGoal(9001), awaitItem())
        }
    }

    @Test
    fun `Last active is counted again as the screen comes back`() = runTest(main) {
        val counting = viewModel(saved, schedulerClock())
        counting.start()
        testScheduler.advanceUntilIdle()
        testScheduler.advanceTimeBy(HALF_MINUTE)
        testScheduler.runCurrent()

        backgroundScope.launch { counting.countMinutes() }
        testScheduler.runCurrent()

        val claude = counting.uiState.value.rows.first { row -> row.name == Agents.claude.name }
        val back = RelativeTime(requireNotNull(Agents.claude.lastActiveAt), Agents.now.plusMillis(HALF_MINUTE))
        assertEquals(AgentsText(DesignR.string.agent_last_active, listOf(back)), claude.activity)
    }

    private fun answer(roster: AgentRoster) {
        source.answer = { FakeAgents.Answer.Roster(roster, Agents.now) }
    }

    private fun answerFailure() {
        source.answer = { FakeAgents.Answer.Fail(DecisionError.UNREACHABLE) }
    }

    private fun viewModel(
        handle: SavedStateHandle,
        clock: Clock = Clock.fixed(Agents.now, ZoneOffset.UTC)
    ): AgentsViewModel = AgentsViewModel(
        Lazy {
            made += 1
            source
        },
        clock,
        handle
    )

    /** A clock that moves with the test's virtual time, from [Agents.now]. */
    private fun schedulerClock(): Clock = object : Clock() {
        override fun getZone(): ZoneId = ZoneOffset.UTC

        override fun withZone(zone: ZoneId): Clock = this

        override fun instant(): Instant = Agents.now.plusMillis(main.scheduler.currentTime)
    }

    private companion object {
        const val MINUTE = 60_000L
        const val HALF_MINUTE = 30_000L

        /** When each other side last answered, both before the roster did. */
        val TARGETS_FETCHED: Instant = Agents.now.minusSeconds(60)
        val GOALS_FETCHED: Instant = Agents.now.minusSeconds(120)
    }
}
