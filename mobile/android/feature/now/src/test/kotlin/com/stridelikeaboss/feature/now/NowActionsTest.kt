package com.stridelikeaboss.feature.now

import app.cash.turbine.test
import com.stridelikeaboss.core.data.Decision
import com.stridelikeaboss.core.data.DecisionError
import com.stridelikeaboss.core.data.HookAttempt
import com.stridelikeaboss.core.data.TaskActionOutcome
import com.stridelikeaboss.core.designsystem.R as DesignR
import dagger.Lazy
import java.time.Duration
import kotlinx.coroutines.CompletableDeferred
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
class NowActionsTest {
    // One scheduler for Main and the test body, so runTest drives the view model's scope.
    private val main = StandardTestDispatcher()
    private val source = FakeDecisions()
    private val actions = FakeTaskActions()
    private val viewModel = NowViewModel(Lazy { source }, Lazy { actions }, FIXED_CLOCK)

    private val state: NowUiState get() = viewModel.uiState.value
    private val ids: List<String> get() = state.visibleCards.map { card -> card.id }
    private val reply: NowSheet.Reply? get() = state.sheet as? NowSheet.Reply

    @Before
    fun setMain() {
        Dispatchers.setMain(main)
    }

    @After
    fun resetMain() {
        Dispatchers.resetMain()
    }

    @Test
    fun `Move to Backlog clears card`() = runTest(main) {
        showCards()
        val loads = source.loads
        source.answer =
            { FakeDecisions.Answer.Inbox(NowDecisions.inbox(NowDecisions.all - NowDecisions.claimExpired), NOW) }

        viewModel.act(card(NowDecisions.claimExpired), NowAction.MOVE_TO_BACKLOG)
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(2702), actions.moves)
        assertFalse("claim-2702" in ids)
        assertEquals(NowNotice.MOVED_TO_BACKLOG, state.notice)
        assertEquals(loads + 1, source.loads)
    }

    @Test
    fun `a moved card stays gone when a list that set out before the move comes back`() = runTest(main) {
        showCards()
        val gate = actions.holdMove()
        viewModel.act(card(NowDecisions.claimExpired), NowAction.MOVE_TO_BACKLOG)
        testScheduler.advanceUntilIdle()
        // The reconnect's load sets out before the move ends, and comes back before the move's own load.
        val late = CompletableDeferred<FakeDecisions.Answer>()
        val after = CompletableDeferred<FakeDecisions.Answer>()
        var asked = 0
        source.answer = { if (++asked == 1) late.await() else after.await() }
        source.reconnected.emit(Unit)
        testScheduler.advanceUntilIdle()

        gate.complete(TaskActionOutcome.DONE)
        testScheduler.advanceUntilIdle()
        late.complete(FakeDecisions.Answer.Inbox(NowDecisions.inbox(), NOW))
        testScheduler.advanceUntilIdle()

        assertFalse("claim-2702" in ids)
        after.complete(
            FakeDecisions.Answer.Inbox(NowDecisions.inbox(NowDecisions.all - NowDecisions.claimExpired), NOW)
        )
        testScheduler.advanceUntilIdle()
    }

    @Test
    fun `a push built before the move does not bring the card back`() = runTest(main) {
        showCards()
        source.answer = { CompletableDeferred<FakeDecisions.Answer>().await() }

        viewModel.act(card(NowDecisions.claimExpired), NowAction.MOVE_TO_BACKLOG)
        testScheduler.advanceUntilIdle()
        source.pushes.emit(NowDecisions.inbox())
        testScheduler.advanceUntilIdle()

        assertFalse("claim-2702" in ids)
        assertTrue("released-2688" in ids)
    }

    @Test
    fun `a moved card comes off the waiting count`() = runTest(main) {
        showCards()
        source.answer = { CompletableDeferred<FakeDecisions.Answer>().await() }

        viewModel.act(card(NowDecisions.claimExpired), NowAction.MOVE_TO_BACKLOG)
        testScheduler.advanceUntilIdle()

        assertEquals(NowDecisions.counts.waiting - 1, state.counts.waiting)
    }

    @Test
    fun `a waiting count already at zero stays at zero after a move`() = runTest(main) {
        showCards()
        source.pushes.emit(NowDecisions.inbox(counts = NowDecisions.counts.copy(waiting = 0)))
        testScheduler.advanceUntilIdle()
        source.answer = { CompletableDeferred<FakeDecisions.Answer>().await() }

        viewModel.act(card(NowDecisions.claimExpired), NowAction.MOVE_TO_BACKLOG)
        testScheduler.advanceUntilIdle()

        assertEquals(0, state.counts.waiting)
    }

    @Test
    fun `a push built before the move leaves the moved card off the waiting count and keeps held up`() = runTest(main) {
        showCards()
        source.answer = { CompletableDeferred<FakeDecisions.Answer>().await() }
        viewModel.act(card(NowDecisions.claimExpired), NowAction.MOVE_TO_BACKLOG)
        testScheduler.advanceUntilIdle()

        source.pushes.emit(NowDecisions.inbox())
        testScheduler.advanceUntilIdle()

        assertEquals(NowDecisions.counts.waiting - 1, state.counts.waiting)
        assertEquals(NowDecisions.counts.heldUp, state.counts.heldUp)
    }

    @Test
    fun `a moved card shows again once a pushed list has left it out`() = runTest(main) {
        showCards()
        source.answer = { CompletableDeferred<FakeDecisions.Answer>().await() }
        viewModel.act(card(NowDecisions.claimExpired), NowAction.MOVE_TO_BACKLOG)
        testScheduler.advanceUntilIdle()

        source.pushes.emit(NowDecisions.inbox(NowDecisions.all - NowDecisions.claimExpired))
        testScheduler.advanceUntilIdle()
        source.pushes.emit(NowDecisions.inbox())
        testScheduler.advanceUntilIdle()

        assertTrue("claim-2702" in ids)
    }

    @Test
    fun `a card moved before sign-out shows in the next session's pushed list`() = runTest(main) {
        showCards()
        source.answer = { CompletableDeferred<FakeDecisions.Answer>().await() }
        viewModel.act(card(NowDecisions.claimExpired), NowAction.MOVE_TO_BACKLOG)
        testScheduler.advanceUntilIdle()

        viewModel.forget()
        showCards()
        source.pushes.emit(NowDecisions.inbox())
        testScheduler.advanceUntilIdle()

        assertTrue("claim-2702" in ids)
    }

    @Test
    fun `a load answered after the move shows the card when the server lists it`() = runTest(main) {
        showCards()

        viewModel.act(card(NowDecisions.claimExpired), NowAction.MOVE_TO_BACKLOG)
        testScheduler.advanceUntilIdle()

        assertTrue("claim-2702" in ids)
    }

    @Test
    fun `a reload that fails after a move keeps Now online with the card gone`() = runTest(main) {
        showCards()
        source.answer = { FakeDecisions.Answer.Fail(DecisionError.REFUSED) }

        viewModel.act(card(NowDecisions.claimExpired), NowAction.MOVE_TO_BACKLOG)
        testScheduler.advanceUntilIdle()

        assertFalse(state.isOffline)
        assertFalse("claim-2702" in ids)
        assertTrue(state.canTap(card(NowDecisions.released), NowAction.REPLY))
    }

    @Test
    fun `a reload that fails after a task moved keeps Now online`() = runTest(main) {
        showCards()
        source.answer = { FakeDecisions.Answer.Fail(DecisionError.REFUSED) }
        actions.moveAnswer = { TaskActionOutcome.TASK_MOVED }

        viewModel.act(card(NowDecisions.claimExpired), NowAction.MOVE_TO_BACKLOG)
        testScheduler.advanceUntilIdle()

        assertFalse(state.isOffline)
        assertEquals(NowNotice.TASK_MOVED, state.notice)
    }

    @Test
    fun `Reply posts a comment`() = runTest(main) {
        showCards()

        viewModel.act(card(NowDecisions.released), NowAction.REPLY)
        viewModel.updateDraft("  返信します 👍\n")
        viewModel.sendReply()
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(2688 to "返信します 👍"), actions.replies)
        assertNull(state.sheet)
        assertEquals(NowNotice.REPLY_SENT, state.notice)
    }

    @Test
    fun `offline disables with Needs a connection`() = runTest(main) {
        showCards()
        viewModel.act(card(NowDecisions.released), NowAction.REPLY)
        viewModel.updateDraft("Board currency, please.")

        source.network.value = false
        testScheduler.advanceUntilIdle()
        viewModel.sendReply()
        viewModel.act(card(NowDecisions.claimExpired), NowAction.MOVE_TO_BACKLOG)
        testScheduler.advanceUntilIdle()

        assertFalse(state.canSendReply)
        assertEquals(NowText(DesignR.string.now_needs_connection), state.replyNote)
        assertFalse(state.canTap(card(NowDecisions.claimExpired), NowAction.MOVE_TO_BACKLOG))
        assertEquals(emptyList<Pair<Int, String>>(), actions.replies)
        assertEquals(emptyList<Int>(), actions.moves)
    }

    @Test
    fun `empty reply cannot be sent`() = runTest(main) {
        showCards()
        viewModel.act(card(NowDecisions.released), NowAction.REPLY)

        viewModel.updateDraft(" \n\t ")
        viewModel.sendReply()
        testScheduler.advanceUntilIdle()

        assertFalse(state.canSendReply)
        assertEquals(emptyList<Pair<Int, String>>(), actions.replies)
        assertEquals(" \n\t ", reply?.draft)
    }

    @Test
    fun `409 shows current state`() = runTest(main) {
        showCards()
        val changed = NowDecisions.claimExpired.copy(title = "Show seat usage, now on the Billing board")
        source.answer = {
            FakeDecisions.Answer.Inbox(NowDecisions.inbox(NowDecisions.all - NowDecisions.claimExpired + changed), NOW)
        }
        actions.moveAnswer = { TaskActionOutcome.TASK_MOVED }

        viewModel.act(card(NowDecisions.claimExpired), NowAction.MOVE_TO_BACKLOG)
        testScheduler.advanceUntilIdle()

        assertEquals(NowNotice.TASK_MOVED, state.notice)
        assertEquals(changed.title, state.cards.single { shown -> shown.id == "claim-2702" }.content.title)
        assertTrue(state.canTap(card(NowDecisions.claimExpired), NowAction.MOVE_TO_BACKLOG))
    }

    @Test
    fun `access removed before Move keeps the card and says so`() = runTest(main) {
        showCards()
        actions.moveAnswer = { TaskActionOutcome.NOT_ALLOWED }

        viewModel.act(card(NowDecisions.claimExpired), NowAction.MOVE_TO_BACKLOG)
        testScheduler.advanceUntilIdle()

        assertTrue("claim-2702" in ids)
        assertEquals(NowNotice.NOT_ALLOWED, state.notice)
    }

    @Test
    fun `a Backlog that cannot take the task keeps the card and says why`() = runTest(main) {
        showCards()
        actions.moveAnswer = { TaskActionOutcome.BACKLOG_UNAVAILABLE }

        viewModel.act(card(NowDecisions.claimExpired), NowAction.MOVE_TO_BACKLOG)
        testScheduler.advanceUntilIdle()

        assertTrue("claim-2702" in ids)
        assertEquals(NowNotice.BACKLOG_UNAVAILABLE, state.notice)
        assertEquals(NowText(DesignR.string.now_backlog_unavailable), state.notice?.text)
    }

    @Test
    fun `a moved task leaves another card's reply and its draft open`() = runTest(main) {
        showCards()
        val move = actions.holdMove()
        viewModel.act(card(NowDecisions.claimExpired), NowAction.MOVE_TO_BACKLOG)
        viewModel.act(card(NowDecisions.released), NowAction.REPLY)
        viewModel.updateDraft("Board currency, please.")
        testScheduler.advanceUntilIdle()

        move.complete(TaskActionOutcome.TASK_MOVED)
        testScheduler.advanceUntilIdle()

        assertEquals(NowNotice.TASK_MOVED, state.notice)
        assertEquals(2688, reply?.taskId)
        assertEquals("Board currency, please.", reply?.draft)
    }

    @Test
    fun `a moved task keeps its own reply while it is on its way`() = runTest(main) {
        showCards()
        val send = actions.holdReply()
        viewModel.act(card(NowDecisions.released), NowAction.REPLY)
        viewModel.updateDraft("Board currency, please.")
        viewModel.sendReply()
        actions.moveAnswer = { TaskActionOutcome.TASK_MOVED }
        viewModel.act(card(NowDecisions.released), NowAction.MOVE_TO_BACKLOG)
        testScheduler.advanceUntilIdle()

        assertEquals(true, reply?.sending)
        send.complete(TaskActionOutcome.DONE)
        testScheduler.advanceUntilIdle()
        assertNull(state.sheet)
    }

    @Test
    fun `a moved task closes its own reply when nothing is on its way`() = runTest(main) {
        showCards()
        viewModel.act(card(NowDecisions.released), NowAction.REPLY)
        viewModel.updateDraft("Board currency, please.")
        actions.moveAnswer = { TaskActionOutcome.TASK_MOVED }

        viewModel.act(card(NowDecisions.released), NowAction.MOVE_TO_BACKLOG)
        testScheduler.advanceUntilIdle()

        assertNull(state.sheet)
        assertEquals(NowNotice.TASK_MOVED, state.notice)
    }

    @Test
    fun `a reply of only invisible characters cannot be sent`() = runTest(main) {
        showCards()
        viewModel.act(card(NowDecisions.released), NowAction.REPLY)

        viewModel.updateDraft("\u200B\u3164\uFE0F")
        viewModel.sendReply()
        testScheduler.advanceUntilIdle()

        assertFalse(state.canSendReply)
        assertEquals(emptyList<Pair<Int, String>>(), actions.replies)
    }

    @Test
    fun `View attempt exit code and duration only`() = runTest(main) {
        showCards()
        actions.attemptAnswer = { HookAttempt.Reported(exitCode = 1, duration = Duration.ofSeconds(48)) }

        viewModel.act(card(NowDecisions.hookFailed), NowAction.VIEW_ATTEMPT)
        assertEquals(NowSheet.Attempt(509, "G509", AttemptState.Loading), state.sheet)
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(509), actions.attempts)
        assertEquals(NowSheet.Attempt(509, "G509", AttemptState.Shown(1, Duration.ofSeconds(48))), state.sheet)
    }

    @Test
    fun `an attempt that cannot be loaded says so`() = runTest(main) {
        showCards()
        actions.attemptAnswer = { HookAttempt.Unavailable }

        viewModel.act(card(NowDecisions.hookFailed), NowAction.VIEW_ATTEMPT)
        testScheduler.advanceUntilIdle()

        assertEquals(NowSheet.Attempt(509, "G509", AttemptState.Unavailable), state.sheet)
    }

    @Test
    fun `reply over 10,000 code points`() = runTest(main) {
        showCards()
        viewModel.act(card(NowDecisions.released), NowAction.REPLY)

        // An emoji is two UTF-16 units and one code point, so 10,000 of them still fit.
        viewModel.updateDraft("👍".repeat(10_000))
        assertTrue(state.canSendReply)
        assertNull(state.replyNote)

        viewModel.updateDraft("👍".repeat(10_000) + "a")
        viewModel.sendReply()
        testScheduler.advanceUntilIdle()

        assertFalse(state.canSendReply)
        assertEquals(NowText(DesignR.string.now_reply_too_long), state.replyNote)
        assertEquals(emptyList<Pair<Int, String>>(), actions.replies)
    }

    @Test
    fun `404 or not_movable reloads`() = runTest(main) {
        showCards()
        val loads = source.loads
        actions.replyAnswer = { TaskActionOutcome.TASK_MOVED }

        viewModel.act(card(NowDecisions.released), NowAction.REPLY)
        viewModel.updateDraft("Board currency, please.")
        viewModel.sendReply()
        testScheduler.advanceUntilIdle()

        assertEquals(loads + 1, source.loads)
        assertNull(state.sheet)
        assertEquals(NowNotice.TASK_MOVED, state.notice)
    }

    @Test
    fun `a reply that fails stays in the sheet with its draft`() = runTest(main) {
        showCards()
        actions.replyAnswer = { TaskActionOutcome.FAILED }

        viewModel.act(card(NowDecisions.released), NowAction.REPLY)
        viewModel.updateDraft("Board currency, please.")
        viewModel.sendReply()
        testScheduler.advanceUntilIdle()

        assertEquals("Board currency, please.", reply?.draft)
        assertFalse(reply?.sending ?: true)
        assertEquals(NowNotice.FAILED.text, state.replyNote)
    }

    @Test
    fun `a reply sent again or changed no longer says the last send failed`() = runTest(main) {
        showCards()
        actions.replyAnswer = { TaskActionOutcome.FAILED }
        viewModel.act(card(NowDecisions.released), NowAction.REPLY)
        viewModel.updateDraft("Board currency, please.")
        viewModel.sendReply()
        testScheduler.advanceUntilIdle()

        val again = actions.holdReply()
        viewModel.sendReply()
        assertNull(state.replyNote)
        again.complete(TaskActionOutcome.FAILED)
        testScheduler.advanceUntilIdle()
        viewModel.updateDraft("Board currency, please!")

        assertNull(state.replyNote)
    }

    @Test
    fun `a reply the server forbids stays in the sheet and says so`() = runTest(main) {
        showCards()
        actions.replyAnswer = { TaskActionOutcome.NOT_ALLOWED }

        viewModel.act(card(NowDecisions.released), NowAction.REPLY)
        viewModel.updateDraft("Board currency, please.")
        viewModel.sendReply()
        testScheduler.advanceUntilIdle()

        assertEquals("Board currency, please.", reply?.draft)
        assertEquals(NowNotice.NOT_ALLOWED.text, state.replyNote)
    }

    @Test
    fun `a reply answered as a full Backlog stays in the sheet as a failure`() = runTest(main) {
        showCards()
        actions.replyAnswer = { TaskActionOutcome.BACKLOG_UNAVAILABLE }

        viewModel.act(card(NowDecisions.released), NowAction.REPLY)
        viewModel.updateDraft("Board currency, please.")
        viewModel.sendReply()
        testScheduler.advanceUntilIdle()

        assertEquals("Board currency, please.", reply?.draft)
        assertEquals(NowNotice.FAILED.text, state.replyNote)
    }

    @Test
    fun `a notice closes, and the next action takes it away`() = runTest(main) {
        showCards()
        actions.moveAnswer = { TaskActionOutcome.NOT_ALLOWED }
        val expired = card(NowDecisions.claimExpired)
        viewModel.act(expired, NowAction.MOVE_TO_BACKLOG)
        testScheduler.advanceUntilIdle()
        viewModel.dismissNotice()
        assertNull(state.notice)

        viewModel.act(expired, NowAction.MOVE_TO_BACKLOG)
        testScheduler.advanceUntilIdle()
        viewModel.act(card(NowDecisions.released), NowAction.REPLY)
        assertNull(state.notice)
        viewModel.dismissSheet()

        viewModel.act(expired, NowAction.MOVE_TO_BACKLOG)
        testScheduler.advanceUntilIdle()
        viewModel.act(card(NowDecisions.hookFailed), NowAction.VIEW_ATTEMPT)
        assertNull(state.notice)
        testScheduler.advanceUntilIdle()
        viewModel.dismissSheet()

        viewModel.act(expired, NowAction.MOVE_TO_BACKLOG)
        testScheduler.advanceUntilIdle()
        viewModel.act(card(NowDecisions.review), NowAction.OPEN_REVIEW)
        assertNull(state.notice)

        viewModel.act(expired, NowAction.MOVE_TO_BACKLOG)
        testScheduler.advanceUntilIdle()
        viewModel.act(expired, NowAction.OPEN_ON_WEB)
        assertNull(state.notice)

        viewModel.act(expired, NowAction.MOVE_TO_BACKLOG)
        testScheduler.advanceUntilIdle()
        viewModel.openBoard(card(NowDecisions.readyEmpty))
        assertNull(state.notice)

        viewModel.act(expired, NowAction.MOVE_TO_BACKLOG)
        testScheduler.advanceUntilIdle()
        val held = actions.holdMove()
        viewModel.act(expired, NowAction.MOVE_TO_BACKLOG)
        assertNull(state.notice)
        held.complete(TaskActionOutcome.FAILED)
        testScheduler.advanceUntilIdle()
    }

    @Test
    fun `an attempt that comes back after its sheet closed opens nothing`() = runTest(main) {
        showCards()
        val answer = CompletableDeferred<HookAttempt>()
        actions.attemptAnswer = { answer.await() }

        viewModel.act(card(NowDecisions.hookFailed), NowAction.VIEW_ATTEMPT)
        viewModel.dismissSheet()
        answer.complete(HookAttempt.Reported(exitCode = 1, duration = Duration.ofSeconds(48)))
        testScheduler.advanceUntilIdle()

        assertNull(state.sheet)
    }

    @Test
    fun `Open on the web adds web=1`() {
        assertEquals(
            NowDestination.Web("https://www.stridelikeaboss.com/boards/7/tasks/2702?web=1"),
            NowCard.of(NowDecisions.claimExpired, NOW).destination(NowAction.OPEN_ON_WEB)
        )
    }

    @Test
    fun `Open review asks the screen to open the task's review`() = runTest(main) {
        showCards()

        viewModel.effects.test {
            viewModel.act(card(NowDecisions.review), NowAction.OPEN_REVIEW)
            assertEquals(NowEffect.Open(NowDestination.Review(2701)), awaitItem())
        }
    }

    @Test
    fun `Open on the web asks the screen to open the page with web=1`() = runTest(main) {
        showCards()

        viewModel.effects.test {
            viewModel.act(card(NowDecisions.claimExpired), NowAction.OPEN_ON_WEB)
            assertEquals(
                NowEffect.Open(NowDestination.Web("https://www.stridelikeaboss.com/boards/7/tasks/2702?web=1")),
                awaitItem()
            )
        }
    }

    @Test
    fun `the Ready card asks the screen to open its board`() = runTest(main) {
        showCards()

        viewModel.effects.test {
            viewModel.openBoard(card(NowDecisions.readyEmpty))
            assertEquals(NowEffect.Open(NowDestination.Backlog(12)), awaitItem())
        }
    }

    @Test
    fun `offline nothing opens`() = runTest(main) {
        showCards()
        source.network.value = false
        testScheduler.advanceUntilIdle()

        viewModel.effects.test {
            viewModel.act(card(NowDecisions.review), NowAction.OPEN_REVIEW)
            viewModel.act(card(NowDecisions.review), NowAction.OPEN_ON_WEB)
            viewModel.openBoard(card(NowDecisions.readyEmpty))
            testScheduler.advanceUntilIdle()
            expectNoEvents()
        }
    }

    @Test
    fun `second tap waits`() = runTest(main) {
        showCards()
        val move = actions.holdMove()
        val send = actions.holdReply()

        viewModel.act(card(NowDecisions.claimExpired), NowAction.MOVE_TO_BACKLOG)
        viewModel.act(card(NowDecisions.claimExpired), NowAction.MOVE_TO_BACKLOG)
        viewModel.act(card(NowDecisions.released), NowAction.REPLY)
        viewModel.updateDraft("Board currency, please.")
        viewModel.sendReply()
        viewModel.sendReply()
        viewModel.updateDraft("Changed while sending")
        viewModel.dismissSheet()
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(2702), actions.moves)
        assertEquals(listOf(2688 to "Board currency, please."), actions.replies)
        assertFalse(state.canTap(card(NowDecisions.claimExpired), NowAction.OPEN_ON_WEB))
        assertEquals("Board currency, please.", reply?.draft)
        move.complete(TaskActionOutcome.FAILED)
        send.complete(TaskActionOutcome.FAILED)
        testScheduler.advanceUntilIdle()
        assertTrue(state.canTap(card(NowDecisions.claimExpired), NowAction.MOVE_TO_BACKLOG))
        assertEquals(NowNotice.FAILED, state.notice)
    }

    @Test
    fun `an answer after sign-out changes nothing`() = runTest(main) {
        showCards()
        val gate = actions.holdMove()
        val send = actions.holdReply()
        viewModel.act(card(NowDecisions.claimExpired), NowAction.MOVE_TO_BACKLOG)
        viewModel.act(card(NowDecisions.released), NowAction.REPLY)
        viewModel.updateDraft("Board currency, please.")
        viewModel.sendReply()
        testScheduler.advanceUntilIdle()

        viewModel.forget()
        gate.complete(TaskActionOutcome.DONE)
        send.complete(TaskActionOutcome.DONE)
        testScheduler.advanceUntilIdle()

        assertNull(state.notice)
        assertEquals(emptySet<String>(), state.moving)
    }

    @Test
    fun `an attempt asked for before sign-out never fills the next session's sheet`() = runTest(main) {
        showCards()
        val before = CompletableDeferred<HookAttempt>()
        val after = CompletableDeferred<HookAttempt>()
        var asked = 0
        actions.attemptAnswer = { if (++asked == 1) before.await() else after.await() }
        viewModel.act(card(NowDecisions.hookFailed), NowAction.VIEW_ATTEMPT)
        testScheduler.advanceUntilIdle()

        viewModel.forget()
        showCards()
        viewModel.act(card(NowDecisions.hookFailed), NowAction.VIEW_ATTEMPT)
        before.complete(HookAttempt.Reported(exitCode = 1, duration = Duration.ofSeconds(48)))
        testScheduler.advanceUntilIdle()

        assertEquals(NowSheet.Attempt(509, "G509", AttemptState.Loading), state.sheet)
        after.complete(HookAttempt.Unavailable)
        testScheduler.advanceUntilIdle()
    }

    private suspend fun showCards() {
        viewModel.start()
        main.scheduler.advanceUntilIdle()
    }

    private fun card(decision: Decision): NowCard = state.cards.single { shown -> shown.id == decision.id }
}
