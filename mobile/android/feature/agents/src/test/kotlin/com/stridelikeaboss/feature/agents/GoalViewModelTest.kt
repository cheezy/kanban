package com.stridelikeaboss.feature.agents

import app.cash.turbine.test
import com.stridelikeaboss.core.data.BoardColumn
import com.stridelikeaboss.core.data.CachedGoal
import com.stridelikeaboss.core.data.GoalDetail
import com.stridelikeaboss.core.designsystem.R as DesignR
import dagger.Lazy
import java.time.Clock
import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import java.time.ZoneOffset
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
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
class GoalViewModelTest {
    // One scheduler for Main and the test body, so runTest drives the view model's scope and its clock.
    private val main = StandardTestDispatcher()
    private val source = FakeGoalDetail()
    private var made = 0

    // Made in the test, after Main is set: its title is shared in viewModelScope at once.
    private val viewModel by lazy {
        GoalViewModel(
            Lazy {
                made += 1
                source
            },
            schedulerClock()
        )
    }

    private val state: GoalUiState get() = viewModel.uiState.value

    @Before
    fun setMain() {
        Dispatchers.setMain(main)
    }

    @After
    fun resetMain() {
        Dispatchers.resetMain()
    }

    @Test
    fun `groups tasks in the web's order`() = runTest(main) {
        val shuffled = GoalDetails.seats.tasks.entries.reversed().associate { (column, tasks) -> column to tasks }
        source.answer = { shown(GoalDetails.seats.copy(tasks = shuffled)) }
        open()

        assertEquals(
            listOf(
                BoardColumn.BACKLOG,
                BoardColumn.READY,
                BoardColumn.DOING,
                BoardColumn.REVIEW,
                BoardColumn.DONE
            ),
            state.goal?.groups?.map { group -> group.column }
        )
        assertEquals(
            listOf(2615, 2613, 2611, 2610, 2608, 2605, 2604),
            state.goal?.groups?.flatMap { group -> group.rows }?.map { row -> row.id }
        )
    }

    @Test
    fun `shows 2 archived when done tasks are archived`() = runTest(main) {
        open()

        assertEquals(
            AgentsText.plural(DesignR.plurals.goal_archived_count, 2, 2),
            group(BoardColumn.DONE).archived
        )
    }

    @Test
    fun `a reviewable Review task opens the review`() = runTest(main) {
        open()

        viewModel.effects.test {
            viewModel.openRow(group(BoardColumn.REVIEW).rows.single())
            assertEquals(GoalEffect.OpenReview(2608), awaitItem())
        }
    }

    @Test
    fun `needs_review false opens the read-only task`() = runTest(main) {
        val notReviewable = GoalDetails.review.copy(reviewable = false)
        source.answer = {
            shown(GoalDetails.seats.copy(tasks = mapOf(BoardColumn.REVIEW to listOf(notReviewable))))
        }
        open()

        viewModel.effects.test {
            viewModel.openRow(group(BoardColumn.REVIEW).rows.single())
            assertEquals(GoalEffect.OpenTask(taskId = 2608, boardId = 7), awaitItem())
        }
    }

    @Test
    fun `a 404 forgets the cache and offers Show Goals`() = runTest(main) {
        save()
        source.answer = { FakeGoalDetail.Answer.Gone }
        open()

        assertEquals(GoalScreenContent.GONE, state.content)
        assertNull(state.fetchedAt)
        assertNull(source.saved[GOAL])
        viewModel.effects.test {
            viewModel.showGoals()
            assertEquals(GoalEffect.ShowGoals, awaitItem())
        }
    }

    @Test
    fun `time in column comes from in_column_since`() = runTest(main) {
        open()

        val row = group(BoardColumn.DOING).rows.first()
        assertEquals(ColumnTime(since = GoalDetails.doing.inColumnSince, now = NOW), row.age)
    }

    @Test
    fun `shows Part of the target`() = runTest(main) {
        open()

        assertEquals(
            AgentsText(DesignR.string.goal_part_of, listOf("Q4 Organizations launch")),
            state.goal?.partOf
        )
    }

    @Test
    fun `an empty group says Nothing in it`() = runTest(main) {
        source.answer = { shown(GoalDetails.seats.copy(tasks = GoalDetails.seats.tasks - BoardColumn.READY)) }
        open()

        assertEquals(nothingIn(DesignR.string.boards_column_ready), group(BoardColumn.READY).empty)
        assertNull(group(BoardColumn.DOING).empty)
    }

    @Test
    fun `a goal with no tasks shows its header over five empty groups`() = runTest(main) {
        source.answer = { shown(GoalDetails.empty) }
        open()

        assertEquals(GoalScreenContent.GOAL, state.content)
        assertEquals("Organization seats", state.goal?.title)
        assertEquals(
            listOf(
                nothingIn(DesignR.string.boards_column_backlog),
                nothingIn(DesignR.string.boards_column_ready),
                nothingIn(DesignR.string.boards_column_doing),
                nothingIn(DesignR.string.boards_column_review),
                nothingIn(DesignR.string.boards_column_done)
            ),
            state.goal?.groups?.map { group -> group.empty }
        )
    }

    @Test
    fun `a goal that lost its last task shows no old rows after a refresh`() = runTest(main) {
        open()
        source.answer = { shown(GoalDetails.empty) }
        refresh()

        assertEquals(emptyList<GoalRowContent>(), state.goal?.groups?.flatMap { group -> group.rows })
    }

    @Test
    fun `the header keeps the server's counts when archived tasks have no row`() = runTest(main) {
        source.answer = { shown(GoalDetails.archivedTasks) }
        open()

        assertEquals(AgentsText.plural(DesignR.plurals.goal_progress_fraction, 2, 2, 2), state.goal?.fraction)
    }

    @Test
    fun `a goal that is not part of a target names none`() = runTest(main) {
        source.answer = { shown(GoalDetails.seats.copy(target = null)) }
        open()

        assertEquals(GoalScreenContent.GOAL, state.content)
        assertNull(state.goal?.partOf)
    }

    @Test
    fun `a goal taken out of its target drops the line at the next refresh`() = runTest(main) {
        open()
        source.answer = { shown(GoalDetails.seats.copy(target = null)) }
        refresh()

        assertNull(state.goal?.partOf)
    }

    @Test
    fun `a goal archived while open is gone at the next load`() = runTest(main) {
        open()
        source.answer = { FakeGoalDetail.Answer.Gone }
        refresh()

        assertNull(state.goal)
        assertEquals(GoalScreenContent.GONE, state.content)
        assertNull(source.saved[GOAL])
    }

    @Test
    fun `a goal archived while the app was away is gone on the return to the front`() = runTest(main) {
        open()
        source.answer = { FakeGoalDetail.Answer.Gone }
        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertEquals(GoalScreenContent.GONE, state.content)
    }

    @Test
    fun `a goal archived while a task was open is gone on the way back`() = runTest(main) {
        open()
        viewModel.leave(GOAL, changingConfigurations = false)
        source.answer = { FakeGoalDetail.Answer.Gone }
        open()

        assertEquals(GoalScreenContent.GONE, state.content)
    }

    @Test
    fun `a failure after a 404 never reads the cache`() = runTest(main) {
        source.answer = { FakeGoalDetail.Answer.Gone }
        open()
        save()
        source.answer = { FakeGoalDetail.Answer.Failed }
        refresh()

        assertEquals(GoalScreenContent.GONE, state.content)
        assertEquals(0, source.reads)
    }

    @Test
    fun `a goal brought back from the archive shows again`() = runTest(main) {
        source.answer = { FakeGoalDetail.Answer.Gone }
        open()
        source.answer = { shown(GoalDetails.seats) }
        refresh()

        assertEquals(GoalScreenContent.GOAL, state.content)
        assertFalse(state.gone)
    }

    @Test
    fun `a 404 clears the goal while a newer request is on its way`() = runTest(main) {
        open()
        val older = source.holdNext()
        viewModel.start()
        testScheduler.runCurrent()
        source.holdNext()
        viewModel.start()
        testScheduler.runCurrent()

        older.complete(FakeGoalDetail.Answer.Gone)
        testScheduler.runCurrent()

        assertEquals(GoalScreenContent.GONE, state.content)
    }

    @Test
    fun `a goal that set out before the 404 never shows after it`() = runTest(main) {
        open()
        val older = source.holdNext()
        viewModel.start()
        testScheduler.runCurrent()
        source.answer = { FakeGoalDetail.Answer.Gone }
        refresh()

        older.complete(shown(GoalDetails.seats))
        testScheduler.advanceUntilIdle()

        assertEquals(GoalScreenContent.GONE, state.content)
        assertNull(source.saved[GOAL])
    }

    @Test
    fun `a 404 that lands while the cache is read keeps the copy off the screen`() = runTest(main) {
        save()
        val older = source.holdNext()
        open()
        val reading = CompletableDeferred<Unit>()
        source.savedGate = reading
        source.answer = { FakeGoalDetail.Answer.Failed }
        viewModel.start()
        testScheduler.runCurrent()

        older.complete(FakeGoalDetail.Answer.Gone)
        testScheduler.runCurrent()
        reading.complete(Unit)
        testScheduler.advanceUntilIdle()

        assertNull(state.goal)
        assertEquals(GoalScreenContent.GONE, state.content)
    }

    @Test
    fun `the source is built only once a goal opens`() = runTest(main) {
        viewModel.start()
        testScheduler.advanceUntilIdle()
        assertEquals(0, made)

        open()
        assertTrue(made > 0)
    }

    @Test
    fun `loads, then shows the goal with its fetch time`() = runTest(main) {
        viewModel.uiState.test {
            assertEquals(GoalUiState(), awaitItem())

            viewModel.open(GOAL)
            assertEquals(GoalScreenContent.LOADING, awaitItem().content)

            val loaded = awaitItem()
            assertEquals(GoalScreenContent.GOAL, loaded.content)
            assertEquals(GoalDetails.fetchedAt, loaded.fetchedAt)
            assertNull(loaded.offlineSince)
        }
    }

    @Test
    fun `a failure shows the saved copy with its fetch time`() = runTest(main) {
        save()
        source.answer = { FakeGoalDetail.Answer.Failed }
        open()

        assertEquals(GoalDetailContent.of(GoalDetails.seats, NOW), state.goal)
        assertEquals(SAVED_AT, state.offlineSince)
    }

    @Test
    fun `a failure with nothing saved says so`() = runTest(main) {
        source.answer = { FakeGoalDetail.Answer.Failed }
        open()

        assertEquals(GoalScreenContent.NOTHING_SAVED, state.content)
    }

    @Test
    fun `a failed refresh keeps what shows and marks it offline`() = runTest(main) {
        open()
        save()
        source.answer = { FakeGoalDetail.Answer.Failed }
        refresh()

        assertNotNull(state.goal)
        assertEquals(GoalDetails.fetchedAt, state.offlineSince)
        assertEquals(0, source.reads)
    }

    @Test
    fun `an answer that lands while the cache is read stays`() = runTest(main) {
        save()
        val older = source.holdNext()
        open()
        val reading = CompletableDeferred<Unit>()
        source.savedGate = reading
        source.answer = { FakeGoalDetail.Answer.Failed }
        viewModel.start()
        testScheduler.runCurrent()

        older.complete(shown(GoalDetails.empty))
        testScheduler.runCurrent()
        reading.complete(Unit)
        testScheduler.advanceUntilIdle()

        assertEquals(GoalDetailContent.of(GoalDetails.empty, NOW), state.goal)
        assertEquals(GoalDetails.fetchedAt, state.fetchedAt)
    }

    @Test
    fun `losing the network names the fetch time`() = runTest(main) {
        open()
        source.network.value = false
        testScheduler.advanceUntilIdle()

        assertEquals(GoalDetails.fetchedAt, state.offlineSince)
    }

    @Test
    fun `coming back online asks again`() = runTest(main) {
        source.network.value = false
        source.answer = { FakeGoalDetail.Answer.Failed }
        open()
        source.answer = { shown(GoalDetails.seats) }
        source.network.value = true
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(GOAL, GOAL), source.asked)
        assertEquals(GoalScreenContent.GOAL, state.content)
        assertNull(state.offlineSince)
    }

    @Test
    fun `an older answer never replaces a newer one`() = runTest(main) {
        val older = source.holdNext()
        open()
        source.answer = { shown(GoalDetails.seats) }
        refresh()

        older.complete(shown(GoalDetails.empty))
        testScheduler.advanceUntilIdle()

        assertEquals(GoalDetailContent.of(GoalDetails.seats, NOW), state.goal)
    }

    @Test
    fun `an older failure never marks a newer answer offline`() = runTest(main) {
        val older = source.holdNext()
        open()
        source.answer = { shown(GoalDetails.seats) }
        refresh()

        older.complete(FakeGoalDetail.Answer.Failed)
        testScheduler.advanceUntilIdle()

        assertNull(state.offlineSince)
    }

    @Test
    fun `opening another goal drops the first one's answer`() = runTest(main) {
        val first = source.holdNext()
        open()
        source.holdNext()
        open(OTHER)

        first.complete(shown(GoalDetails.seats))
        testScheduler.advanceUntilIdle()

        assertEquals(OTHER, state.goalId)
        assertEquals(GoalScreenContent.LOADING, state.content)
    }

    @Test
    fun `opening another goal never shows the first one`() = runTest(main) {
        open()
        source.holdNext()
        open(OTHER)

        assertNull(state.goal)
        assertEquals(GoalScreenContent.LOADING, state.content)
    }

    @Test
    fun `a saved copy read for the first goal never shows on another`() = runTest(main) {
        save()
        val reading = CompletableDeferred<Unit>()
        source.savedGate = reading
        source.answer = { FakeGoalDetail.Answer.Failed }
        open()
        source.holdNext()
        open(OTHER)

        reading.complete(Unit)
        testScheduler.advanceUntilIdle()

        assertNull(state.goal)
        assertEquals(GoalScreenContent.LOADING, state.content)
    }

    @Test
    fun `opening the same goal twice loads once`() = runTest(main) {
        open()
        open()

        assertEquals(listOf(GOAL), source.asked)
    }

    @Test
    fun `coming back from a task shows the goal while it loads again`() = runTest(main) {
        open()
        viewModel.leave(GOAL, changingConfigurations = false)
        source.holdNext()
        open()

        assertEquals(listOf(GOAL, GOAL), source.asked)
        assertEquals(GoalScreenContent.GOAL, state.content)
    }

    @Test
    fun `a goal opened in another's place is still followed when the old screen goes`() = runTest(main) {
        open()
        open(OTHER)
        viewModel.leave(GOAL, changingConfigurations = false)

        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(GOAL, OTHER, OTHER), source.asked)
    }

    @Test
    fun `a new configuration loads nothing again`() = runTest(main) {
        open()
        viewModel.leave(GOAL, changingConfigurations = true)
        open()

        assertEquals(listOf(GOAL), source.asked)
    }

    @Test
    fun `a return to the front loads the open goal again`() = runTest(main) {
        open()
        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(GOAL, GOAL), source.asked)
    }

    @Test
    fun `a return to the front loads nothing once the screen went`() = runTest(main) {
        open()
        viewModel.leave(GOAL, changingConfigurations = false)
        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(GOAL), source.asked)
    }

    @Test
    fun `signing out clears the goal and drops a late answer`() = runTest(main) {
        open()
        val late = source.holdNext()
        viewModel.start()
        testScheduler.runCurrent()
        viewModel.forget()
        late.complete(shown(GoalDetails.seats))
        testScheduler.advanceUntilIdle()

        assertEquals(GoalUiState(), state)
    }

    @Test
    fun `after signing out the network asks for nothing`() = runTest(main) {
        open()
        viewModel.forget()
        source.network.value = false
        testScheduler.advanceUntilIdle()
        source.network.value = true
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(GOAL), source.asked)
    }

    @Test
    fun `a pull shows refreshing until its answer`() = runTest(main) {
        open()
        val answer = source.holdNext()
        refresh()
        assertTrue(state.refreshing)

        answer.complete(shown(GoalDetails.seats))
        testScheduler.advanceUntilIdle()
        assertFalse(state.refreshing)
    }

    @Test
    fun `a second pull while one is out asks nothing`() = runTest(main) {
        open()
        source.holdNext()
        refresh()
        refresh()

        assertEquals(listOf(GOAL, GOAL), source.asked)
    }

    @Test
    fun `a pull with no goal open asks nothing`() = runTest(main) {
        refresh()

        assertEquals(emptyList<Int>(), source.asked)
        assertFalse(state.refreshing)
    }

    @Test
    fun `the time in the column counts on at the next minute while the screen shows`() = runTest(main) {
        open()
        backgroundScope.launch { viewModel.countMinutes() }
        testScheduler.advanceTimeBy(MINUTE)
        testScheduler.runCurrent()

        val age = group(BoardColumn.DOING).rows.first().age
        assertEquals(Duration.ofMinutes(10), Duration.between(age.since, age.now))
    }

    @Test
    fun `the time in the column catches up when the screen comes back`() = runTest(main) {
        open()
        testScheduler.advanceTimeBy(HALF_MINUTE)
        backgroundScope.launch { viewModel.countMinutes() }
        testScheduler.runCurrent()

        assertEquals(NOW.plusMillis(HALF_MINUTE), group(BoardColumn.DOING).rows.first().age.now)
    }

    @Test
    fun `a minute after a 404 shows no goal again`() = runTest(main) {
        open()
        source.answer = { FakeGoalDetail.Answer.Gone }
        refresh()
        backgroundScope.launch { viewModel.countMinutes() }
        testScheduler.advanceTimeBy(MINUTE)
        testScheduler.runCurrent()

        assertNull(state.goal)
    }

    @Test
    fun `a minute after signing out shows no goal again`() = runTest(main) {
        open()
        viewModel.forget()
        backgroundScope.launch { viewModel.countMinutes() }
        testScheduler.advanceTimeBy(MINUTE)
        testScheduler.runCurrent()

        assertEquals(GoalUiState(), state)
    }

    @Test
    fun `the title is the goal's identifier once it shows, and none once it is gone`() = runTest(main) {
        viewModel.title.test {
            assertNull(awaitItem())

            viewModel.open(GOAL)
            assertEquals(GoalTitle(GOAL, "G512"), awaitItem())

            source.answer = { FakeGoalDetail.Answer.Gone }
            viewModel.refresh()
            assertNull(awaitItem())
        }
    }

    @Test
    fun `the screen of another goal shows a fresh state`() {
        val shown = GoalDetails.state(GoalDetails.seats)

        assertEquals(shown, shown.shownFor(GOAL))
        assertEquals(GoalUiState(goalId = OTHER), shown.shownFor(OTHER))
    }

    private fun group(column: BoardColumn): GoalGroupContent =
        checkNotNull(state.goal).groups.single { group -> group.column == column }

    private fun nothingIn(column: Int): AgentsText =
        AgentsText(DesignR.string.boards_column_empty, listOf(AgentsText(column)))

    private fun TestScope.open(goalId: Int = GOAL) {
        viewModel.open(goalId)
        testScheduler.runCurrent()
    }

    private fun TestScope.refresh() {
        viewModel.refresh()
        testScheduler.runCurrent()
    }

    private fun save() {
        source.saved[GOAL] = CachedGoal(GoalDetails.seats, SAVED_AT)
    }

    private fun shown(detail: GoalDetail) = FakeGoalDetail.Answer.Shown(detail)

    /** A clock that moves with the test's virtual time, from [NOW]. */
    private fun schedulerClock(): Clock = object : Clock() {
        override fun getZone(): ZoneId = ZoneOffset.UTC

        override fun withZone(zone: ZoneId): Clock = this

        override fun instant(): Instant = NOW.plusMillis(main.scheduler.currentTime)
    }

    private companion object {
        const val GOAL = 512
        const val OTHER = 514
        const val MINUTE = 60_000L
        const val HALF_MINUTE = 30_000L
        val NOW: Instant = GoalDetails.fetchedAt
        val SAVED_AT: Instant = Instant.parse("2026-12-16T09:00:00Z")
    }
}
