package com.stridelikeaboss.feature.agents

import app.cash.turbine.test
import com.stridelikeaboss.core.data.CachedGoalPage
import com.stridelikeaboss.core.data.DecisionError
import com.stridelikeaboss.core.data.GoalFilterCounts
import com.stridelikeaboss.core.data.GoalsFilter
import com.stridelikeaboss.core.data.ListedGoal
import com.stridelikeaboss.core.designsystem.R as DesignR
import dagger.Lazy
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
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class GoalsViewModelTest {
    // One scheduler for Main and the test body, so runTest drives the view model's scope.
    private val main = StandardTestDispatcher()
    private val source = FakeGoals()
    private var made = 0
    private val viewModel = GoalsViewModel(
        Lazy {
            made += 1
            source
        }
    )

    private val state: GoalsUiState get() = viewModel.uiState.value
    private val ids: List<Int> get() = state.rows.map { row -> row.id }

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
    fun `Open is the default filter`() = runTest(main) {
        start()

        assertEquals(GoalsFilter.OPEN, state.filter)
        assertEquals(listOf(GoalsFilter.OPEN to 1), source.asked)
        assertEquals(GoalsContent.LIST, state.content)
    }

    @Test
    fun `No target shows only goals outside targets`() = runTest(main) {
        start()

        select(GoalsFilter.NO_TARGET)

        assertEquals(GoalsFilter.NO_TARGET to 1, source.asked.last())
        assertEquals(listOf(498, 471), ids)
        assertEquals(listOf(false, false), state.rows.map { row -> row.hasTarget })
    }

    @Test
    fun `Done shows what the server answers for Done`() = runTest(main) {
        start()

        select(GoalsFilter.DONE)

        assertEquals(GoalsFilter.DONE to 1, source.asked.last())
        assertEquals(listOf(440), ids)
    }

    @Test
    fun `the device filters nothing the server sent`() = runTest(main) {
        source.page(Goals.page(listOf(Goals.invites, Goals.seats)))
        start()

        select(GoalsFilter.NO_TARGET)

        assertEquals(listOf(440, 512), ids)
    }

    @Test
    fun `choosing the chosen filter asks nothing`() = runTest(main) {
        start()

        select(GoalsFilter.OPEN)

        assertEquals(1, source.asked.size)
    }

    @Test
    fun `an empty filter shows its empty state`() = runTest(main) {
        start()
        source.page(Goals.page(emptyList()))

        select(GoalsFilter.NO_TARGET)

        assertEquals(GoalsContent.EMPTY, state.content)
        assertFalse(state.showsMore)
    }

    @Test
    fun `an empty filter keeps the counts of all three`() = runTest(main) {
        source.page(Goals.page(emptyList()).copy(counts = GoalFilterCounts(open = 0, done = 14, noTarget = 0)))

        start()

        assertEquals(listOf(0, 14, 0), state.chips.map { chip -> chip.count })
        assertEquals(0, state.openCount)
    }

    @Test
    fun `a filter emptied since shows its empty state on a refresh`() = runTest(main) {
        start()
        source.page(Goals.page(emptyList()))

        refresh()

        assertEquals(GoalsContent.EMPTY, state.content)
        assertEquals(emptyList<Int>(), ids)
    }

    @Test
    fun `rows are newest first`() = runTest(main) {
        start()

        assertEquals(listOf(512, 498, 471), ids)
    }

    @Test
    fun `loading shows the skeleton and no counts`() = runTest(main) {
        source.holdNext()
        start()

        assertEquals(GoalsContent.LOADING, state.content)
        assertEquals(listOf(null, null, null), state.chips.map { chip -> chip.count })
        assertNull(state.openCount)
    }

    @Test
    fun `the chips say which filter is chosen and how many goals match`() = runTest(main) {
        start()

        select(GoalsFilter.DONE)

        assertEquals(
            listOf(
                GoalsFilterChip(GoalsFilter.OPEN, selected = false, count = 6),
                GoalsFilterChip(GoalsFilter.DONE, selected = true, count = 14),
                GoalsFilterChip(GoalsFilter.NO_TARGET, selected = false, count = 2)
            ),
            state.chips
        )
        assertEquals(
            listOf(DesignR.string.goals_filter_open, DesignR.string.goal_done, DesignR.string.goals_no_target),
            state.chips.map { chip -> chip.label }
        )
    }

    @Test
    fun `Show more loads the next page`() = runTest(main) {
        source.page(FIRST, SECOND)
        start()
        assertTrue(state.canShowMore)

        showMore()

        assertEquals(listOf(GoalsFilter.OPEN to 1, GoalsFilter.OPEN to 2), source.asked)
        assertEquals(listOf(512, 498, 471), ids)
        assertFalse(state.showsMore)
    }

    @Test
    fun `Show more waits for the page it asked for`() = runTest(main) {
        source.page(FIRST, SECOND)
        start()
        source.holdNext()

        showMore()
        viewModel.showMore()
        testScheduler.advanceUntilIdle()

        assertTrue(state.showsMore)
        assertFalse(state.canShowMore)
        assertEquals(2, source.asked.size)
    }

    @Test
    fun `Show more on the last page asks nothing`() = runTest(main) {
        start()

        showMore()

        assertEquals(1, source.asked.size)
    }

    @Test
    fun `Show more that fails keeps the rows and can be asked again`() = runTest(main) {
        source.page(FIRST, SECOND)
        start()
        source.fail()
        showMore()
        assertEquals(listOf(512, 498), ids)
        assertTrue(state.canShowMore)

        source.page(FIRST, SECOND)
        showMore()

        assertEquals(listOf(512, 498, 471), ids)
    }

    @Test
    fun `a goal that moved onto the next page shows once, where it stands`() = runTest(main) {
        source.page(FIRST, Goals.page(listOf(Goals.webhooks, Goals.docs), total = 3))
        start()

        showMore()

        assertEquals(listOf(512, 498, 471), ids)
    }

    @Test
    fun `a changed total reads again from page 1`() = runTest(main) {
        source.page(FIRST, SECOND)
        start()
        source.page(GROWN, Goals.page(listOf(Goals.webhooks, Goals.docs), total = 4))

        showMore()

        assertEquals(listOf(1, 2, 1), source.asked.map { (_, page) -> page })
        assertEquals(listOf(NEWEST.id, 512), ids)
        assertTrue(state.canShowMore)
    }

    @Test
    fun `a goal added while paging shows no gap and no double`() = runTest(main) {
        source.page(FIRST, SECOND)
        start()
        source.page(GROWN, Goals.page(listOf(Goals.webhooks, Goals.docs), total = 4))

        showMore()
        showMore()

        assertEquals(listOf(NEWEST.id, 512, 498, 471), ids)
        assertFalse(state.showsMore)
    }

    @Test
    fun `a goal finished while paging reads again from page 1`() = runTest(main) {
        source.page(FIRST, SECOND)
        start()
        val shrunk = Goals.page(listOf(Goals.seats, Goals.docs), total = 2)
        source.page(shrunk, Goals.page(emptyList(), total = 2))

        showMore()

        assertEquals(listOf(512, 471), ids)
        assertFalse(state.showsMore)
    }

    @Test
    fun `a changed total whose page 1 fails keeps the rows, offline, with Show more back`() = runTest(main) {
        source.page(FIRST, SECOND)
        start()
        source.answer = { _, page ->
            if (page == 1) FakeGoals.Answer.Fail(UNREACHABLE) else FakeGoals.Answer.Page(SECOND.copy(total = 9))
        }

        showMore()

        assertEquals(listOf(512, 498), ids)
        assertEquals(Goals.fetchedAt, state.offlineSince)
        assertTrue(state.canShowMore)
    }

    @Test
    fun `the changed total updates the counts`() = runTest(main) {
        source.page(FIRST, SECOND)
        start()
        val grown = GoalFilterCounts(open = 7, done = 14, noTarget = 2)
        source.page(GROWN.copy(counts = grown), SECOND.copy(total = 4, counts = grown))

        showMore()

        assertEquals(7, state.openCount)
    }

    @Test
    fun `a next page's counts replace the first page's`() = runTest(main) {
        source.page(FIRST, SECOND.copy(counts = GoalFilterCounts(open = 6, done = 15, noTarget = 1)))
        start()

        showMore()

        assertEquals(listOf(6, 15, 1), state.chips.map { chip -> chip.count })
    }

    @Test
    fun `each filter keeps its own rows`() = runTest(main) {
        start()
        select(GoalsFilter.DONE)
        source.holdNext()

        select(GoalsFilter.OPEN)

        assertEquals(listOf(512, 498, 471), ids)
        assertEquals(listOf(440), state.list(GoalsFilter.DONE).rows.map { row -> row.id })
    }

    @Test
    fun `a filter not shown before loads with none of another's rows`() = runTest(main) {
        start()
        source.holdNext()

        select(GoalsFilter.DONE)

        assertEquals(emptyList<Int>(), ids)
        assertEquals(GoalsContent.LOADING, state.content)
    }

    @Test
    fun `an answer that lands after another filter was chosen stays with its own`() = runTest(main) {
        val open = CompletableDeferred<FakeGoals.Answer>()
        source.answer = { filter, _ ->
            if (filter == GoalsFilter.OPEN) open.await() else FakeGoals.Answer.Page(Goals.page(filter))
        }
        start()
        select(GoalsFilter.DONE)

        open.complete(FakeGoals.Answer.Page(Goals.page(GoalsFilter.OPEN)))
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(440), ids)
        assertEquals(3, state.list(GoalsFilter.OPEN).rows.size)
    }

    @Test
    fun `another filter's Show more leaves this one's free`() = runTest(main) {
        source.page(FIRST, SECOND)
        start()
        select(GoalsFilter.NO_TARGET)
        source.holdNext()
        showMore()

        select(GoalsFilter.OPEN)

        assertTrue(state.canShowMore)
        assertFalse(state.copy(filter = GoalsFilter.NO_TARGET).canShowMore)
    }

    @Test
    fun `older counts never replace a newer answer's`() = runTest(main) {
        val open = CompletableDeferred<FakeGoals.Answer>()
        val newer = GoalFilterCounts(open = 5, done = 15, noTarget = 2)
        source.answer = { filter, _ ->
            if (filter == GoalsFilter.OPEN) {
                open.await()
            } else {
                FakeGoals.Answer.Page(Goals.page(filter).copy(counts = newer))
            }
        }
        start()
        select(GoalsFilter.DONE)

        open.complete(FakeGoals.Answer.Page(Goals.page(GoalsFilter.OPEN)))
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(5, 15, 2), state.chips.map { chip -> chip.count })
    }

    @Test
    fun `tapping a goal opens Goal status`() = runTest(main) {
        start()

        viewModel.effects.test {
            viewModel.openGoal(state.rows[1])
            assertEquals(GoalsEffect.OpenGoal(498), awaitItem())
        }
    }

    @Test
    fun `goals of several workspaces with one identifier both show`() = runTest(main) {
        source.page(Goals.page(listOf(Goals.seats, Goals.twin)))
        start()

        assertEquals(listOf("G512", "G512"), state.rows.map { row -> row.identifier })
        assertEquals(listOf("Platform", "Hosting"), state.rows.map { row -> row.board })
    }

    @Test
    fun `a goal of another workspace opens by its own id`() = runTest(main) {
        source.page(Goals.page(listOf(Goals.seats, Goals.twin)))
        start()

        viewModel.effects.test {
            viewModel.openGoal(state.rows[1])
            assertEquals(GoalsEffect.OpenGoal(Goals.twin.id), awaitItem())
        }
    }

    @Test
    fun `a goal of another workspace on the next page is no double of the first`() = runTest(main) {
        source.page(
            Goals.page(listOf(Goals.seats), total = 2, nextPage = 2),
            Goals.page(listOf(Goals.twin), total = 2)
        )
        start()

        showMore()

        assertEquals(listOf(512, Goals.twin.id), ids)
    }

    @Test
    fun `pull to refresh asks for the chosen filter again`() = runTest(main) {
        start()
        select(GoalsFilter.DONE)
        val later = Goals.fetchedAt.plusSeconds(600)
        source.answer = { _, _ -> FakeGoals.Answer.Page(Goals.page(listOf(Goals.docs)), later) }

        viewModel.refresh()
        assertTrue(state.refreshing)
        testScheduler.advanceUntilIdle()

        assertFalse(state.refreshing)
        assertEquals(GoalsFilter.DONE to 1, source.asked.last())
        assertEquals(listOf(471), ids)
        assertEquals(later, state.list.fetchedAt)
    }

    @Test
    fun `a second pull while one refreshes asks nothing`() = runTest(main) {
        start()
        source.holdNext()

        viewModel.refresh()
        testScheduler.advanceUntilIdle()
        viewModel.refresh()
        testScheduler.advanceUntilIdle()

        assertEquals(2, source.asked.size)
    }

    @Test
    fun `a refresh that fails keeps the rows and goes offline`() = runTest(main) {
        start()
        source.fail()

        refresh()

        assertEquals(listOf(512, 498, 471), ids)
        assertEquals(Goals.fetchedAt, state.offlineSince)
        assertFalse(state.refreshing)
    }

    @Test
    fun `a filter whose answer came is not offline for another's failure`() = runTest(main) {
        start()
        source.fail()
        select(GoalsFilter.DONE)
        assertEquals(GoalsContent.NOTHING_SAVED, state.content)

        source.holdNext()
        select(GoalsFilter.OPEN)

        assertFalse(state.isOffline)
    }

    @Test
    fun `a failed first load shows the filter's saved page offline`() = runTest(main) {
        val savedAt = Goals.fetchedAt.minusSeconds(3600)
        source.saved[GoalsFilter.OPEN] = CachedGoalPage(FIRST, savedAt)
        source.fail()

        start()

        assertEquals(listOf(512, 498), ids)
        assertEquals(savedAt, state.offlineSince)
        assertEquals(6, state.openCount)
    }

    @Test
    fun `a saved page's counts never replace an answer's`() = runTest(main) {
        start()
        val old = GoalFilterCounts(open = 1, done = 1, noTarget = 1)
        source.saved[GoalsFilter.DONE] =
            CachedGoalPage(Goals.page(GoalsFilter.DONE).copy(counts = old), Goals.fetchedAt)
        source.fail()

        select(GoalsFilter.DONE)

        assertEquals(listOf(440), ids)
        assertEquals(listOf(6, 14, 2), state.chips.map { chip -> chip.count })
    }

    @Test
    fun `a failed first load with nothing saved says so`() = runTest(main) {
        source.saved[GoalsFilter.DONE] = CachedGoalPage(Goals.page(GoalsFilter.DONE), Goals.fetchedAt)
        source.fail()

        start()

        assertEquals(GoalsContent.NOTHING_SAVED, state.content)
        assertNull(state.offlineSince)
    }

    @Test
    fun `coming back online asks for the chosen filter again`() = runTest(main) {
        start()
        source.network.value = false
        testScheduler.advanceUntilIdle()
        assertEquals(Goals.fetchedAt, state.offlineSince)
        assertEquals(1, source.asked.size)

        source.network.value = true
        testScheduler.advanceUntilIdle()

        assertEquals(2, source.asked.size)
        assertNull(state.offlineSince)
    }

    @Test
    fun `an answer older than one shown is dropped`() = runTest(main) {
        val first = source.holdNext()
        start()
        source.page(Goals.page(listOf(Goals.docs)))
        refresh()

        first.complete(FakeGoals.Answer.Page(Goals.page(Goals.open)))
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(471), ids)
        assertEquals(listOf(true, false), source.shown)
    }

    @Test
    fun `a failure older than the answer shown says nothing`() = runTest(main) {
        val first = source.holdNext()
        start()
        source.page(Goals.page(Goals.open))
        refresh()

        first.complete(FakeGoals.Answer.Fail(UNREACHABLE))
        testScheduler.advanceUntilIdle()

        assertFalse(state.isOffline)
    }

    @Test
    fun `a saved page read late never replaces a newer answer`() = runTest(main) {
        val gate = CompletableDeferred<Unit>()
        source.savedGate = gate
        source.saved[GoalsFilter.OPEN] = CachedGoalPage(Goals.page(listOf(Goals.invites)), Goals.fetchedAt)
        source.fail()
        start()
        source.page(Goals.page(Goals.open))
        refresh()

        gate.complete(Unit)
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(512, 498, 471), ids)
        assertFalse(state.isOffline)
    }

    @Test
    fun `a next page that lands after a newer page 1 is dropped`() = runTest(main) {
        source.page(FIRST, SECOND)
        start()
        val second = source.holdNext()
        showMore()
        source.page(GROWN, SECOND)
        refresh()

        second.complete(FakeGoals.Answer.Page(SECOND))
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(NEWEST.id, 512), ids)
        assertEquals(listOf(true, true, false), source.shown)
        assertTrue(state.canShowMore)
    }

    @Test
    fun `a dropped next page never frees the Show more asked since`() = runTest(main) {
        source.page(FIRST, SECOND)
        start()
        val dropped = source.holdNext()
        showMore()
        source.page(FIRST, SECOND)
        refresh()
        source.holdNext()
        showMore()

        dropped.complete(FakeGoals.Answer.Page(SECOND))
        testScheduler.advanceUntilIdle()

        assertFalse(state.canShowMore)
    }

    @Test
    fun `a refresh that fails after Show more never swaps the rows for the saved page`() = runTest(main) {
        source.page(FIRST, SECOND)
        source.saved[GoalsFilter.OPEN] = CachedGoalPage(FIRST, Goals.fetchedAt)
        start()
        showMore()
        source.fail()

        refresh()

        assertEquals(listOf(512, 498, 471), ids)
    }

    @Test
    fun `a return to the front asks again and follows the network once`() = runTest(main) {
        start()
        start()

        assertEquals(2, source.asked.size)
        assertEquals(1, source.network.subscriptionCount.value)
    }

    @Test
    fun `the last person's refresh never ends the next one's`() = runTest(main) {
        start()
        val old = source.holdNext()
        refresh()
        viewModel.forget()
        start()
        source.holdNext()
        refresh()

        old.complete(FakeGoals.Answer.Page(Goals.page(Goals.open)))
        testScheduler.advanceUntilIdle()

        assertTrue(state.refreshing)
    }

    @Test
    fun `sign-out resets to Open`() = runTest(main) {
        start()
        select(GoalsFilter.DONE)

        viewModel.forget()

        assertEquals(GoalsFilter.OPEN, state.filter)
        assertEquals(GoalsUiState(), state)
    }

    @Test
    fun `the next person starts on Open with their own goals`() = runTest(main) {
        start()
        select(GoalsFilter.NO_TARGET)
        viewModel.forget()
        source.page(Goals.page(listOf(Goals.twin)))

        start()

        assertEquals(GoalsFilter.OPEN to 1, source.asked.last())
        assertEquals(listOf(Goals.twin.id), ids)
    }

    @Test
    fun `a sign-out drops an answer on its way`() = runTest(main) {
        val late = source.holdNext()
        start()

        viewModel.forget()
        late.complete(FakeGoals.Answer.Page(Goals.page(Goals.open)))
        testScheduler.advanceUntilIdle()

        assertEquals(GoalsUiState(), state)
        assertEquals(listOf(false), source.shown)
    }

    @Test
    fun `a sign-out drops a next page on its way`() = runTest(main) {
        source.page(FIRST, SECOND)
        start()
        val late = source.holdNext()
        showMore()

        viewModel.forget()
        late.complete(FakeGoals.Answer.Page(SECOND))
        testScheduler.advanceUntilIdle()

        assertEquals(GoalsUiState(), state)
    }

    @Test
    fun `a sign-out drops a failure on its way`() = runTest(main) {
        source.saved[GoalsFilter.OPEN] = CachedGoalPage(FIRST, Goals.fetchedAt)
        val late = source.holdNext()
        start()

        viewModel.forget()
        late.complete(FakeGoals.Answer.Fail(UNREACHABLE))
        testScheduler.advanceUntilIdle()

        assertEquals(GoalsUiState(), state)
    }

    @Test
    fun `a sign-out drops a saved page read late`() = runTest(main) {
        val gate = CompletableDeferred<Unit>()
        source.savedGate = gate
        source.saved[GoalsFilter.OPEN] = CachedGoalPage(FIRST, Goals.fetchedAt)
        source.fail()
        start()

        viewModel.forget()
        gate.complete(Unit)
        testScheduler.advanceUntilIdle()

        assertEquals(GoalsUiState(), state)
    }

    @Test
    fun `after a sign-out the network asks for nothing`() = runTest(main) {
        start()
        viewModel.forget()

        source.network.value = false
        testScheduler.advanceUntilIdle()
        source.network.value = true
        testScheduler.advanceUntilIdle()

        assertEquals(1, source.asked.size)
    }

    @Test
    fun `the next person's side follows the network`() = runTest(main) {
        start()
        viewModel.forget()
        start()

        source.network.value = false
        testScheduler.advanceUntilIdle()

        assertTrue(state.isOffline)
    }

    private fun TestScope.start() {
        viewModel.start()
        testScheduler.advanceUntilIdle()
    }

    private fun TestScope.select(filter: GoalsFilter) {
        viewModel.select(filter)
        testScheduler.advanceUntilIdle()
    }

    private fun TestScope.showMore() {
        viewModel.showMore()
        testScheduler.advanceUntilIdle()
    }

    private fun TestScope.refresh() {
        viewModel.refresh()
        testScheduler.advanceUntilIdle()
    }

    private companion object {
        val UNREACHABLE = DecisionError.UNREACHABLE

        /** Three goals over two pages. */
        val FIRST = Goals.page(listOf(Goals.seats, Goals.webhooks), total = 3, nextPage = 2)
        val SECOND = Goals.page(listOf(Goals.docs), total = 3)

        /** Page 1 once [NEWEST] came: every goal moved down by one. */
        val NEWEST: ListedGoal = Goals.seats.copy(id = 530, identifier = "G530", title = "Rotate the signing keys")
        val GROWN = Goals.page(listOf(NEWEST, Goals.seats), total = 4, nextPage = 2)
    }
}
