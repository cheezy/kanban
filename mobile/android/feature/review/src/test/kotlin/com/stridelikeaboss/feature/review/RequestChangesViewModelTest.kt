package com.stridelikeaboss.feature.review

import androidx.lifecycle.SavedStateHandle
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.data.ChangesAnswer
import com.stridelikeaboss.core.data.ChangesRefusal
import com.stridelikeaboss.core.data.ChangesSend
import com.stridelikeaboss.core.data.ReviewConflict
import com.stridelikeaboss.core.data.ReviewOutcome
import com.stridelikeaboss.core.data.ReviewSection
import com.stridelikeaboss.core.data.ReviewVerdictResult
import com.stridelikeaboss.core.designsystem.R as DesignR
import dagger.Lazy
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runCurrent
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
import org.junit.runner.RunWith

/** The Request changes sheet's view model over a fake source. */
@RunWith(AndroidJUnit4::class)
class RequestChangesViewModelTest {
    // One scheduler for Main and the test body, so runTest drives the view model's scope.
    private val main = StandardTestDispatcher()
    private val changes = FakeChangesSource()
    private val reviews = FakeReviewSource()
    private val saved = SavedStateHandle()
    private var keys = 0
    private val viewModel = model()
    private val outcomes = mutableListOf<ChangesOutcome>()

    private val state: RequestChangesUiState get() = viewModel.uiState.value
    private val target = seatCountTarget()

    @Before
    fun setMain() {
        Dispatchers.setMain(main)
    }

    @After
    fun resetMain() {
        Dispatchers.resetMain()
    }

    @Test
    fun `Send is disabled until text is entered`() = runTest(main) {
        opened()
        assertFalse(state.canSend)

        viewModel.type("Cover the empty seat list.")

        assertTrue(state.canSend)
        assertNull(state.message)
    }

    @Test
    fun `a chip inserts the verdict's note`() = runTest(main) {
        opened()
        val chip = state.chips.single()
        assertEquals(ChangesFinding(ReviewSection.PATTERNS, Reviews.FAILED_NOTE), chip.finding)

        viewModel.add(chip.finding)

        assertEquals(Reviews.FAILED_NOTE, state.text)
        assertFalse(state.chips.single().enabled)
    }

    @Test
    fun `a chip adds its note once, at the end`() = runTest(main) {
        opened()
        viewModel.type("Move the query.  \n")

        viewModel.add(state.chips.single().finding)
        viewModel.add(state.chips.single().finding)

        assertEquals("Move the query.\n\n${Reviews.FAILED_NOTE}", state.text)
    }

    @Test
    fun `a pitfall chip inserts its note`() = runTest(main) {
        val pitfall = "Counts seats in the template."
        val review = Reviews.seatCount.copy(
            verdicts = Reviews.seatCount.verdicts.map { verdict ->
                if (verdict.section ==
                    ReviewSection.PITFALLS
                ) {
                    ReviewVerdictResult(ReviewSection.PITFALLS, "failed", pitfall)
                } else {
                    verdict
                }
            }
        )
        viewModel.open(ReviewContent(review).changesTarget())
        runCurrent()

        assertEquals(
            listOf(ReviewSection.PATTERNS, ReviewSection.PITFALLS),
            state.chips.map { chip ->
                chip.finding.section
            }
        )
        viewModel.add(state.chips.last().finding)
        assertEquals(pitfall, state.text)
    }

    @Test
    fun `two chips add their notes in turn, each once, at the end`() = runTest(main) {
        val pitfall = "Counts seats in the template."
        val review = Reviews.seatCount.copy(
            verdicts = Reviews.seatCount.verdicts.filter { verdict -> verdict.section != ReviewSection.PITFALLS } +
                ReviewVerdictResult(ReviewSection.PITFALLS, "failed", pitfall)
        )
        viewModel.open(ReviewContent(review).changesTarget())
        runCurrent()
        viewModel.type("Move the query.")

        val (verdict, pitfallChip) = state.chips.map { chip -> chip.finding }
        viewModel.add(verdict)
        viewModel.add(pitfallChip)
        viewModel.add(verdict)

        assertEquals("Move the query.\n\n${Reviews.FAILED_NOTE}\n\n$pitfall", state.text)
    }

    @Test
    fun `zero-width text counts as blank`() = runTest(main) {
        opened()

        viewModel.type("​⁠ \n")

        assertEquals(ChangesNotes.BLANK, state.notes)
        assertFalse(state.canSend)
        assertNull(state.message)
    }

    @Test
    fun `more than 10,000 codepoints is refused`() = runTest(main) {
        opened()

        viewModel.type("a".repeat(ChangesNotes.MAX_CODEPOINTS + 1))

        assertFalse(state.canSend)
        assertEquals(ChangesLine(DesignR.string.review_changes_too_long, warns = true), state.message)
    }

    @Test
    fun `10,000 codepoints in surrogate pairs can be sent`() = runTest(main) {
        opened()

        viewModel.type("😀".repeat(ChangesNotes.MAX_CODEPOINTS))

        assertTrue(state.canSend)
    }

    @Test
    fun `a NUL character is refused`() = runTest(main) {
        opened()

        viewModel.type("Fix\u0000 it")

        assertEquals(ChangesNotes.UNSENDABLE, state.notes)
        assertFalse(state.canSend)
        assertEquals(ChangesLine(DesignR.string.review_changes_refused, warns = true), state.message)
    }

    @Test
    fun `sends and shows Changes requested`() = runTest(main) {
        opened()
        viewModel.type("  Cover the empty seat list.\n")

        viewModel.send()
        runCurrent()

        assertEquals(
            listOf(
                FakeChangesSource.Sent(
                    Reviews.TASK_ID,
                    Reviews.seatCount.reviewRequestedAt,
                    "Cover the empty seat list.",
                    "key-1"
                )
            ),
            changes.sent
        )
        assertEquals(
            listOf(ChangesOutcome.Sent(Reviews.TASK_ID, ChangesRequestedNotice("W2701", "Claude"))),
            outcomes
        )
        assertFalse(state.open)
        assertEquals("", state.text)
    }

    @Test
    fun `sending forgets the cached review`() = runTest(main) {
        opened()
        viewModel.type("Cover the empty seat list.")

        viewModel.send()
        runCurrent()

        assertEquals(listOf(Reviews.TASK_ID), changes.forgotten)
    }

    @Test
    fun `a 409 shows Already decided`() = runTest(main) {
        val decided = ReviewConflict.AlreadyDecided("Ana", ReviewOutcome.APPROVED, null)
        changes.sends = listOf(ChangesSend.Answered(ChangesAnswer.Conflict(decided)))
        opened()
        viewModel.type("Cover the empty seat list.")

        viewModel.send()
        runCurrent()

        assertEquals(listOf(ChangesOutcome.Conflict(Reviews.TASK_ID, decided)), outcomes)
        assertEquals(listOf(Reviews.TASK_ID), changes.forgotten)
        assertFalse(state.open)
    }

    @Test
    fun `a resubmitted review keeps its cache`() = runTest(main) {
        changes.sends = listOf(ChangesSend.Answered(ChangesAnswer.Conflict(ReviewConflict.Resubmitted)))
        opened()
        viewModel.type("Cover the empty seat list.")

        viewModel.send()
        runCurrent()

        assertEquals(listOf(ChangesOutcome.Conflict(Reviews.TASK_ID, ReviewConflict.Resubmitted)), outcomes)
        assertEquals(emptyList<Int>(), changes.forgotten)
    }

    @Test
    fun `a 404 closes the sheet and says the review is gone`() = runTest(main) {
        changes.sends = listOf(ChangesSend.Answered(ChangesAnswer.Gone))
        opened()
        viewModel.type("Cover the empty seat list.")

        viewModel.send()
        runCurrent()

        assertEquals(listOf(ChangesOutcome.Gone(Reviews.TASK_ID)), outcomes)
        assertEquals(listOf(Reviews.TASK_ID), changes.forgotten)
        assertFalse(state.open)
    }

    @Test
    fun `a transport failure resends once with the same key`() = runTest(main) {
        changes.sends = listOf(ChangesSend.Unreachable, ChangesSend.Answered(ChangesAnswer.Requested))
        opened()
        viewModel.type("Cover the empty seat list.")

        viewModel.send()
        runCurrent()

        assertEquals(listOf("key-1", "key-1"), changes.sent.map { sent -> sent.key })
        assertEquals("Cover the empty seat list.", changes.sent[0].notes)
        assertEquals(changes.sent[0], changes.sent[1])
        assertEquals(1, outcomes.size)
    }

    @Test
    fun `a second transport failure keeps the notes and says it failed`() = runTest(main) {
        changes.sends = listOf(ChangesSend.Unreachable)
        opened()
        viewModel.type("Cover the empty seat list.")

        viewModel.send()
        runCurrent()

        assertEquals(2, changes.sent.size)
        assertTrue(state.open)
        assertEquals("Cover the empty seat list.", state.text)
        assertEquals(ChangesLine(DesignR.string.now_action_failed, warns = true), state.message)
        assertEquals(emptyList<ChangesOutcome>(), outcomes)
    }

    @Test
    fun `a send after a failure takes a new key`() = runTest(main) {
        changes.sends =
            listOf(ChangesSend.Unreachable, ChangesSend.Unreachable, ChangesSend.Answered(ChangesAnswer.Requested))
        opened()
        viewModel.type("Cover the empty seat list.")
        viewModel.send()
        runCurrent()

        viewModel.send()
        runCurrent()

        assertEquals(listOf("key-1", "key-1", "key-2"), changes.sent.map { sent -> sent.key })
    }

    @Test
    fun `plan_required keeps the notes and shows the plans link`() = runTest(main) {
        changes.sends = listOf(ChangesSend.Answered(ChangesAnswer.Refused(ChangesRefusal.PLAN_REQUIRED)))
        opened()
        viewModel.type("Cover the empty seat list.")

        viewModel.send()
        runCurrent()

        assertTrue(state.open)
        assertTrue(state.planRequired)
        assertEquals("Cover the empty seat list.", state.text)
        viewModel.dismissPlan()
        assertFalse(state.planRequired)
    }

    @Test
    fun `refused notes say why and keep the sheet open`() = runTest(main) {
        changes.sends = listOf(ChangesSend.Answered(ChangesAnswer.Refused(ChangesRefusal.NOTES_REFUSED)))
        opened()
        viewModel.type("Cover the empty seat list.")

        viewModel.send()
        runCurrent()

        assertEquals(RequestChangesProblem.NOTES_REFUSED, state.problem)
        viewModel.dismissProblem()
        assertNull(state.problem)
    }

    @Test
    fun `a 403 says the person may not decide`() = runTest(main) {
        changes.sends = listOf(ChangesSend.Answered(ChangesAnswer.Refused(ChangesRefusal.NOT_ALLOWED)))
        opened()
        viewModel.type("Cover the empty seat list.")

        viewModel.send()
        runCurrent()

        assertEquals(RequestChangesProblem.NOT_ALLOWED, state.problem)
    }

    @Test
    fun `a rate limit reads as a failure`() = runTest(main) {
        changes.sends = listOf(ChangesSend.Answered(ChangesAnswer.Refused(ChangesRefusal.RATE_LIMITED)))
        opened()
        viewModel.type("Cover the empty seat list.")

        viewModel.send()
        runCurrent()

        assertEquals(RequestChangesProblem.FAILED, state.problem)
        assertEquals(1, changes.sent.size)
    }

    @Test
    fun `the sheet stays open while sending`() = runTest(main) {
        val held = changes.holdNext()
        opened()
        viewModel.type("Cover the empty seat list.")
        viewModel.send()
        runCurrent()

        viewModel.dismiss()
        viewModel.type("changed")
        viewModel.add(target.findings.single())

        assertTrue(state.open)
        assertTrue(state.sending)
        assertTrue(state.readOnly)
        assertFalse(state.canSend)
        assertFalse(state.canDismiss)
        assertEquals("Cover the empty seat list.", state.text)
        held.complete(ChangesSend.Answered(ChangesAnswer.Requested))
        runCurrent()
        assertFalse(state.open)
    }

    @Test
    fun `a close asked for while sending waits for the answer`() = runTest(main) {
        val held = changes.holdNext()
        changes.sends = listOf(ChangesSend.Answered(ChangesAnswer.Refused(ChangesRefusal.FAILED)))
        opened()
        viewModel.type("Cover the empty seat list.")
        viewModel.send()
        runCurrent()

        viewModel.close()
        assertTrue(state.open)
        held.complete(ChangesSend.Answered(ChangesAnswer.Refused(ChangesRefusal.FAILED)))
        runCurrent()

        assertFalse(state.open)
        assertEquals("", state.text)
    }

    @Test
    fun `Cancel keeps the notes for the next open`() = runTest(main) {
        opened()
        viewModel.type("Cover the empty seat list.")

        viewModel.dismiss()
        assertFalse(state.open)
        viewModel.open(target)

        assertEquals("Cover the empty seat list.", state.text)
    }

    @Test
    fun `another review opens with an empty field`() = runTest(main) {
        opened()
        viewModel.type("Cover the empty seat list.")
        viewModel.dismiss()

        viewModel.open(target.copy(taskId = Reviews.TASK_ID + 1))

        assertEquals("", state.text)
    }

    @Test
    fun `the notes outlive the view model`() = runTest(main) {
        opened()
        viewModel.type("Cover the empty seat list.")

        val restored = model()
        restored.open(target)

        assertEquals("Cover the empty seat list.", restored.uiState.value.text)
    }

    @Test
    fun `the longest notes the server takes outlive the view model whole`() = runTest(main) {
        val longest = "\uD83D\uDE00".repeat(ChangesNotes.MAX_CODEPOINTS)
        opened()
        viewModel.type(longest)

        val restored = model()
        restored.open(target)

        assertEquals(longest, restored.uiState.value.text)
        assertTrue(restored.uiState.value.canSend)
    }

    @Test
    fun `a pasted log stays on the screen and is saved only in part`() = runTest(main) {
        val log = "x".repeat(1_000_000)
        opened()
        viewModel.type(log)

        val restored = model()
        restored.open(target)

        assertEquals(log, state.text)
        assertEquals(20_001, restored.uiState.value.text.length)
        assertFalse(restored.uiState.value.canSend)
    }

    @Test
    fun `the open sheet comes back with its notes after the process ended`() = runTest(main) {
        opened()
        viewModel.type("Cover the empty seat list.")

        val restored = model()
        restored.resume(target)

        assertTrue(restored.uiState.value.open)
        assertEquals("Cover the empty seat list.", restored.uiState.value.text)
    }

    @Test
    fun `notes from before the process ended are sent on the version they were written about`() = runTest(main) {
        opened()
        viewModel.type("Cover the empty seat list.")
        val restored = model()

        restored.resume(target.copy(reviewRequestedAt = target.reviewRequestedAt?.plusHours(1)))
        restored.send()
        runCurrent()

        assertNotNull(target.reviewRequestedAt)
        assertEquals(target.reviewRequestedAt, changes.sent.single().requestedAt)
    }

    @Test
    fun `a dismissed sheet stays closed after the process ended`() = runTest(main) {
        opened()
        viewModel.dismiss()

        val restored = model()
        restored.resume(target)

        assertFalse(restored.uiState.value.open)
    }

    @Test
    fun `another review's sheet does not come back`() = runTest(main) {
        opened()

        val restored = model()
        restored.resume(target.copy(taskId = Reviews.TASK_ID + 1))

        assertFalse(restored.uiState.value.open)
    }

    @Test
    fun `a sent request does not come back`() = runTest(main) {
        opened()
        viewModel.type("Cover the empty seat list.")
        viewModel.send()
        runCurrent()

        viewModel.resume(target)

        assertFalse(state.open)
        assertEquals(emptySet<String>(), saved.keys())
    }

    @Test
    fun `the open sheet keeps its problem while its review loads again`() = runTest(main) {
        changes.sends = listOf(ChangesSend.Answered(ChangesAnswer.Refused(ChangesRefusal.NOT_ALLOWED)))
        opened()
        viewModel.type("Cover the empty seat list.")
        viewModel.send()
        runCurrent()

        viewModel.resume(target)

        assertEquals(RequestChangesProblem.NOT_ALLOWED, state.problem)
    }

    @Test
    fun `leaving for a new configuration keeps the sheet`() = runTest(main) {
        opened()
        viewModel.type("Cover the empty seat list.")

        viewModel.leave(Reviews.TASK_ID, changingConfigurations = true)
        runCurrent()
        assertTrue(state.open)
        viewModel.leave(Reviews.TASK_ID, changingConfigurations = false)
        runCurrent()

        assertFalse(state.open)
        assertNull(saved.get<String>("request_changes_text"))
    }

    @Test
    fun `a second screen of the review keeps the sheet and its notes`() = runTest(main) {
        viewModel.enter(Reviews.TASK_ID)
        opened()
        viewModel.type("Cover the empty seat list.")

        viewModel.leave(Reviews.TASK_ID, changingConfigurations = false)
        viewModel.enter(Reviews.TASK_ID)
        runCurrent()

        assertEquals("Cover the empty seat list.", state.text)
        assertTrue(state.open)
    }

    @Test
    fun `leaving one review never closes the sheet on another`() = runTest(main) {
        opened()

        viewModel.leave(Reviews.TASK_ID + 1, changingConfigurations = false)
        runCurrent()

        assertTrue(state.open)
    }

    @Test
    fun `offline the sheet cannot send and says it needs a connection`() = runTest(main) {
        opened()
        viewModel.type("Cover the empty seat list.")

        reviews.network.value = false
        runCurrent()

        assertFalse(state.canSend)
        assertEquals(ChangesLine(DesignR.string.now_needs_connection, warns = false), state.message)
        viewModel.send()
        runCurrent()
        assertEquals(emptyList<FakeChangesSource.Sent>(), changes.sent)
    }

    @Test
    fun `the footnote names the agent`() = runTest(main) {
        opened()

        assertEquals(ReviewText(DesignR.string.review_changes_footnote, listOf("Claude")), state.footnote)
        viewModel.open(target.copy(taskId = Reviews.TASK_ID + 1, agent = null))
        assertEquals(ReviewText(DesignR.string.review_changes_footnote_no_agent), state.footnote)
    }

    private fun model(): RequestChangesViewModel = RequestChangesViewModel(
        RequestChangesFlow(Lazy { changes }) { "key-${++keys}" },
        Lazy { reviews },
        saved
    )

    private fun TestScope.opened() {
        backgroundScope.launch { viewModel.settled.collect { outcome -> outcomes += outcome } }
        viewModel.open(target)
        runCurrent()
    }
}
