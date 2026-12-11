package com.stridelikeaboss.feature.now

import com.stridelikeaboss.core.data.CachedInbox
import com.stridelikeaboss.core.data.DecisionCounts
import com.stridelikeaboss.core.data.DecisionError
import dagger.Lazy
import java.time.Duration
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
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

class NowViewModelTest {
    // One scheduler for Main and the test body, so runTest drives the view model's scope.
    private val main = StandardTestDispatcher()
    private val source = FakeDecisions()
    private var made = 0
    private val viewModel = NowViewModel(
        Lazy {
            made += 1
            source
        },
        Lazy { FakeTaskActions() },
        FIXED_CLOCK
    )

    private val state: NowUiState get() = viewModel.uiState.value
    private val ids: List<String> get() = state.visibleCards.map { card -> card.id }

    @Before
    fun setMain() {
        Dispatchers.setMain(main)
    }

    @After
    fun resetMain() {
        Dispatchers.resetMain()
    }

    @Test
    fun `keeps the server's order`() = runTest(main) {
        val reversed = NowDecisions.all.reversed()
        source.answer = { FakeDecisions.Answer.Inbox(NowDecisions.inbox(reversed), NOW) }

        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertEquals(reversed.map { decision -> decision.id }, ids)
        assertEquals(NowContent.CARDS, state.content)
        assertEquals(NowDecisions.counts, state.counts)
    }

    @Test
    fun `filters by Reviews, Problems and Ready`() = runTest(main) {
        viewModel.start()
        testScheduler.advanceUntilIdle()

        viewModel.select(NowFilter.REVIEWS)
        assertEquals(listOf("review-2701"), ids)
        viewModel.select(NowFilter.PROBLEMS)
        assertEquals(listOf("claim-2702", "hook-509", "released-2688"), ids)
        viewModel.select(NowFilter.READY)
        assertEquals(listOf("ready-12"), ids)
        viewModel.select(NowFilter.ALL)
        assertEquals(NowDecisions.all.map { decision -> decision.id }, ids)
        assertEquals(listOf(5, 1, 3, 1), NowFilter.entries.map(state::count))
    }

    @Test
    fun `a live update removes a cleared card`() = runTest(main) {
        viewModel.start()
        testScheduler.advanceUntilIdle()

        // Another reviewer approved W2701 while Now was open.
        val left = NowDecisions.all.drop(1)
        source.pushes.emit(NowDecisions.inbox(left, DecisionCounts(waiting = 4, heldUp = 3, agentsWorking = 3)))
        testScheduler.advanceUntilIdle()

        assertEquals(left.map { decision -> decision.id }, ids)
        assertEquals(4, state.counts.waiting)
    }

    @Test
    fun `a live update adds a new card`() = runTest(main) {
        source.answer = { FakeDecisions.Answer.Inbox(NowDecisions.inbox(listOf(NowDecisions.released)), NOW) }
        viewModel.start()
        testScheduler.advanceUntilIdle()

        source.pushes.emit(NowDecisions.inbox(listOf(NowDecisions.review, NowDecisions.released)))
        testScheduler.advanceUntilIdle()

        assertEquals(listOf("review-2701", "released-2688"), ids)
    }

    @Test
    fun `offline shows cached cards with the fetch time`() = runTest(main) {
        val fetchedAt = NOW.minus(Duration.ofHours(3))
        source.saved = CachedInbox(NowDecisions.inbox(listOf(NowDecisions.review)), fetchedAt)
        source.answer = { FakeDecisions.Answer.Fail(DecisionError.UNREACHABLE) }

        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertEquals(listOf("review-2701"), ids)
        assertTrue(state.isOffline)
        assertEquals(fetchedAt, state.offlineSince)
        assertEquals(NowContent.CARDS, state.content)
    }

    @Test
    fun `a failed reload keeps the cards shown and marks them offline`() = runTest(main) {
        viewModel.start()
        testScheduler.advanceUntilIdle()
        source.saved = CachedInbox(NowDecisions.inbox(listOf(NowDecisions.released)), NOW.minus(Duration.ofDays(1)))
        source.answer = { FakeDecisions.Answer.Fail(DecisionError.REFUSED) }

        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertEquals(NowDecisions.all.map { decision -> decision.id }, ids)
        assertEquals(NOW, state.offlineSince)
    }

    @Test
    fun `losing the network marks the screen offline and getting it back reloads`() = runTest(main) {
        viewModel.start()
        testScheduler.advanceUntilIdle()

        source.network.value = false
        testScheduler.advanceUntilIdle()
        assertTrue(state.isOffline)
        assertEquals(1, source.loads)

        source.network.value = true
        testScheduler.advanceUntilIdle()
        assertFalse(state.isOffline)
        assertEquals(2, source.loads)
    }

    @Test
    fun `nothing waiting shows the empty state`() = runTest(main) {
        source.answer = { FakeDecisions.Answer.Inbox(NowDecisions.inbox(emptyList()), NOW) }

        viewModel.start()
        assertEquals(NowContent.LOADING, state.content)
        testScheduler.advanceUntilIdle()

        assertEquals(NowContent.EMPTY, state.content)
        assertFalse(state.isOffline)
    }

    @Test
    fun `a live update during a reload is not lost`() = runTest(main) {
        viewModel.start()
        testScheduler.advanceUntilIdle()
        val gate = source.holdNext()

        viewModel.start()
        testScheduler.advanceUntilIdle()
        val pushed = listOf(NowDecisions.hookFailed)
        source.pushes.emit(NowDecisions.inbox(pushed))
        testScheduler.advanceUntilIdle()
        gate.complete(FakeDecisions.Answer.Inbox(NowDecisions.inbox(), NOW.minus(Duration.ofSeconds(1))))
        testScheduler.advanceUntilIdle()

        assertEquals(listOf("hook-509"), ids)
        // The late answer was dropped, so it was not cached over the push either.
        assertEquals(listOf(true, false), source.shown)
    }

    @Test
    fun `buttons come from the server's actions and never approve`() = runTest(main) {
        viewModel.start()
        testScheduler.advanceUntilIdle()

        val buttons = state.cards.associate { card -> card.id to card.buttons }
        assertEquals(listOf(NowAction.OPEN_REVIEW, NowAction.OPEN_ON_WEB), buttons["review-2701"])
        assertEquals(listOf(NowAction.MOVE_TO_BACKLOG, NowAction.OPEN_ON_WEB), buttons["claim-2702"])
        assertEquals(listOf(NowAction.VIEW_ATTEMPT, NowAction.OPEN_ON_WEB), buttons["hook-509"])
        assertEquals(listOf(NowAction.REPLY, NowAction.MOVE_TO_BACKLOG), buttons["released-2688"])
        assertEquals(emptyList<NowAction>(), buttons["ready-12"])
        assertTrue(state.cards.first { card -> card.id == "ready-12" }.opensBacklog)
    }

    @Test
    fun `a late answer from before a sign-out is dropped`() = runTest(main) {
        val gate = source.holdNext()
        viewModel.start()
        testScheduler.advanceUntilIdle()

        viewModel.forget()
        gate.complete(FakeDecisions.Answer.Inbox(NowDecisions.inbox(), NOW))
        testScheduler.advanceUntilIdle()

        assertEquals(emptyList<String>(), ids)
        assertEquals(NowContent.LOADING, state.content)
        assertEquals(listOf(false), source.shown)
    }

    @Test
    fun `a failure from before a sign-out shows no saved cards`() = runTest(main) {
        val gate = source.holdNext()
        source.saved = CachedInbox(NowDecisions.inbox(), NOW)
        viewModel.start()
        testScheduler.advanceUntilIdle()

        viewModel.forget()
        gate.complete(FakeDecisions.Answer.Fail(DecisionError.UNREACHABLE))
        testScheduler.advanceUntilIdle()

        assertEquals(NowUiState(), state)
    }

    @Test
    fun `a sign-out while the saved list is read shows nothing`() = runTest(main) {
        source.answer = { FakeDecisions.Answer.Fail(DecisionError.UNREACHABLE) }
        source.saved = CachedInbox(NowDecisions.inbox(), NOW)
        val reading = CompletableDeferred<Unit>()
        source.reading = reading
        viewModel.start()
        testScheduler.advanceUntilIdle()

        viewModel.forget()
        reading.complete(Unit)
        testScheduler.advanceUntilIdle()

        assertEquals(NowUiState(), state)
    }

    @Test
    fun `a load after a failed one clears the offline mark`() = runTest(main) {
        source.answer = { FakeDecisions.Answer.Fail(DecisionError.UNREACHABLE) }
        source.saved = CachedInbox(NowDecisions.inbox(), NOW)
        viewModel.start()
        testScheduler.advanceUntilIdle()
        assertTrue(state.isOffline)
        source.answer = { FakeDecisions.Answer.Inbox(NowDecisions.inbox(), NOW) }

        source.reconnected.emit(Unit)
        testScheduler.advanceUntilIdle()

        assertFalse(state.isOffline)
    }

    @Test
    fun `a sign-in after a sign-out follows the live channel again`() = runTest(main) {
        viewModel.start()
        testScheduler.advanceUntilIdle()
        viewModel.forget()
        viewModel.start()
        testScheduler.advanceUntilIdle()

        source.pushes.emit(NowDecisions.inbox(listOf(NowDecisions.readyEmpty)))
        testScheduler.advanceUntilIdle()

        assertEquals(listOf("ready-12"), ids)
    }

    @Test
    fun `a push after a sign-out is not shown`() = runTest(main) {
        viewModel.start()
        testScheduler.advanceUntilIdle()

        viewModel.forget()
        source.pushes.emit(NowDecisions.inbox())
        testScheduler.advanceUntilIdle()

        assertEquals(NowUiState(), state)
    }

    @Test
    fun `reconnecting reloads the list`() = runTest(main) {
        viewModel.start()
        testScheduler.advanceUntilIdle()
        source.answer = { FakeDecisions.Answer.Inbox(NowDecisions.inbox(listOf(NowDecisions.readyEmpty)), NOW) }

        source.reconnected.emit(Unit)
        testScheduler.advanceUntilIdle()

        assertEquals(2, source.loads)
        assertEquals(listOf("ready-12"), ids)
    }

    @Test
    fun `offline with nothing cached shows the empty offline state`() = runTest(main) {
        source.answer = { FakeDecisions.Answer.Fail(DecisionError.UNREACHABLE) }

        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertEquals(NowContent.NOTHING_SAVED, state.content)
        assertNull(state.offlineSince)
    }

    @Test
    fun `starting again follows the live channel once`() = runTest(main) {
        viewModel.start()
        viewModel.start()
        testScheduler.advanceUntilIdle()

        source.reconnected.emit(Unit)
        testScheduler.advanceUntilIdle()

        // Two starts and one reconnect: a second follower would load a fourth time.
        assertEquals(3, source.loads)
    }

    @Test
    fun `the source is made at the first start`() = runTest(main) {
        testScheduler.advanceUntilIdle()
        assertEquals(0, made)

        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertTrue(made > 0)
    }
}
