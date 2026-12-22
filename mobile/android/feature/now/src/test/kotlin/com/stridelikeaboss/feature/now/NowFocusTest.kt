package com.stridelikeaboss.feature.now

import dagger.Lazy
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** Bringing the card a tap outside the app asked for into view. */
class NowFocusTest {
    private val main = StandardTestDispatcher()
    private val source = FakeDecisions()
    private val actions = FakeTaskActions()
    private val viewModel = NowViewModel(Lazy { source }, Lazy { actions }, FIXED_CLOCK)

    private val state: NowUiState get() = viewModel.uiState.value

    @Before
    fun setMain() {
        Dispatchers.setMain(main)
    }

    @After
    fun resetMain() {
        Dispatchers.resetMain()
    }

    @Test
    fun `the index counts the rows above the cards`() {
        // Filters and the sorted heading are always there.
        assertEquals(3, CARDS.copy(focusedCardId = "claim-2702").focusIndex)
    }

    @Test
    fun `the offline banner moves the index down one`() {
        assertEquals(4, CARDS.copy(online = false, focusedCardId = "claim-2702").focusIndex)
    }

    @Test
    fun `a notice moves the index down one`() {
        assertEquals(4, CARDS.copy(notice = NowNotice.REPLY_SENT, focusedCardId = "claim-2702").focusIndex)
    }

    @Test
    fun `the index counts only the cards the filter shows`() {
        val problems = CARDS.copy(filter = NowFilter.PROBLEMS, focusedCardId = "claim-2702")

        assertEquals(2, problems.focusIndex)
    }

    @Test
    fun `a card the list lacks has no index`() {
        assertNull(CARDS.copy(focusedCardId = "review-1").focusIndex)
    }

    @Test
    fun `no focus has no index`() {
        assertNull(CARDS.focusIndex)
    }

    @Test
    fun `the rows above the cards are in the screen's order`() {
        assertEquals(listOf(NowRow.FILTERS, NowRow.SORTED), CARDS.leadingRows)
        assertEquals(NowRow.entries, CARDS.copy(online = false, notice = NowNotice.REPLY_SENT).leadingRows)
    }

    @Test
    fun `a focus shows every kind`() = runTest(main) {
        started()
        viewModel.select(NowFilter.REVIEWS)

        viewModel.focus("claim-2702")

        assertEquals(NowFilter.ALL, state.filter)
        assertEquals(3, state.focusIndex)
    }

    @Test
    fun `a focus on a card that shows loads nothing`() = runTest(main) {
        started()

        viewModel.focus("claim-2702")
        testScheduler.advanceUntilIdle()

        assertEquals(1, source.loads)
    }

    @Test
    fun `a focus on a card the list lacks loads again and finds it`() = runTest(main) {
        source.answer = { FakeDecisions.Answer.Inbox(NowDecisions.inbox(listOf(NowDecisions.review)), NOW) }
        started()
        source.answer = { FakeDecisions.Answer.Inbox(NowDecisions.inbox(), NOW) }

        viewModel.focus("claim-2702")
        assertNull(state.focusIndex)
        testScheduler.advanceUntilIdle()

        assertEquals(2, source.loads)
        assertEquals(3, state.focusIndex)
    }

    @Test
    fun `a focus before the first list waits for it`() = runTest(main) {
        val gate = source.holdNext()
        started()

        viewModel.focus("claim-2702")
        gate.complete(FakeDecisions.Answer.Inbox(NowDecisions.inbox(), NOW))
        testScheduler.advanceUntilIdle()

        assertEquals(1, source.loads)
        assertEquals(3, state.focusIndex)
    }

    @Test
    fun `a focus on no card keeps the filter`() = runTest(main) {
        started()
        viewModel.select(NowFilter.PROBLEMS)

        viewModel.focus(null)

        assertEquals(NowFilter.PROBLEMS, state.filter)
        assertNull(state.focusedCardId)
    }

    @Test
    fun `a focus on no card drops the one before it`() = runTest(main) {
        started()
        viewModel.focus("claim-2702")

        viewModel.focus(null)

        assertNull(state.focusedCardId)
    }

    @Test
    fun `a focus that came into view is cleared`() = runTest(main) {
        started()
        viewModel.focus("claim-2702")

        viewModel.focusShown()

        assertNull(state.focusIndex)
    }

    @Test
    fun `choosing a filter drops a focus still waiting for its card`() = runTest(main) {
        started()
        viewModel.focus("review-1")

        viewModel.select(NowFilter.PROBLEMS)

        assertNull(state.focusedCardId)
    }

    @Test
    fun `a sign-out drops the focus`() = runTest(main) {
        started()
        viewModel.focus("claim-2702")

        viewModel.forget()

        assertNull(state.focusedCardId)
    }

    @Test
    fun `a focus closes an open reply`() = runTest(main) {
        started()
        openReply()

        viewModel.focus("claim-2702")

        assertNull(state.sheet)
    }

    @Test
    fun `a focus keeps a reply on its way`() = runTest(main) {
        actions.replyAnswer = { CompletableDeferred<Nothing>().await() }
        started()
        openReply()
        viewModel.updateDraft("Example")
        viewModel.sendReply()

        viewModel.focus("claim-2702")

        assertTrue((state.sheet as NowSheet.Reply).sending)
    }

    private fun kotlinx.coroutines.test.TestScope.started() {
        viewModel.start()
        testScheduler.advanceUntilIdle()
    }

    private fun openReply() {
        viewModel.act(state.cards.first { card -> card.id == "released-2688" }, NowAction.REPLY)
        assertTrue(state.sheet is NowSheet.Reply)
    }

    private companion object {
        val CARDS = NowUiState(
            cards = NowDecisions.all.map { decision -> NowCard.of(decision, NOW) },
            counts = NowDecisions.counts,
            fetchedAt = NOW,
            hasAnswer = true
        )
    }
}
