package com.stridelikeaboss.feature.review

import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.data.ApproveAnswer
import com.stridelikeaboss.core.data.ApproveSend
import com.stridelikeaboss.core.data.CachedReview
import com.stridelikeaboss.core.data.DecisionError
import com.stridelikeaboss.core.data.Review
import com.stridelikeaboss.core.data.ReviewConflict
import com.stridelikeaboss.core.data.ReviewSize
import com.stridelikeaboss.core.designsystem.R as DesignR
import dagger.Lazy
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.Channel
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
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/** The AndroidLarge guard: the server's approvable_here and its 422 decide it, and the web button stands in for Approve. */
@RunWith(AndroidJUnit4::class)
class LargeChangeTest {
    // One scheduler for Main and the test body, so runTest drives the view model's scope.
    private val main = StandardTestDispatcher()
    private val source = FakeReviewSource()
    private val approval = FakeApprovalSource()
    private val viewModel = ReviewViewModel(
        Lazy { source },
        FIXED_CLOCK,
        ApproveFlow(Lazy { approval }, FakeApprovalSigning(), CountingKeys()),
        ApprovalPrompts(ApplicationProvider.getApplicationContext())
    )

    private val state: ReviewUiState get() = viewModel.uiState.value

    @Before
    fun setMain() {
        Dispatchers.setMain(main)
    }

    @After
    fun resetMain() {
        Dispatchers.resetMain()
    }

    @Test
    fun `approvable_here false shows the banner and web button`() = runTest(main) {
        opened(Reviews.large)

        assertEquals(Reviews.large.size.text(), state.largeChangeText)
        assertTrue(state.approvesElsewhere)
        assertTrue(state.canOpenOnWeb)
        assertFalse(state.canApprove)
        assertTrue(state.canRequestChanges)
    }

    @Test
    fun `approvable_here true keeps Approve`() = runTest(main) {
        opened(Reviews.seatCount)

        assertNull(state.largeChangeText)
        assertFalse(state.approvesElsewhere)
        assertFalse(state.canOpenOnWeb)
        assertTrue(state.canApprove)
    }

    @Test
    fun `11 files and more lines than any limit keep Approve while the server says approvable_here`() = runTest(main) {
        opened(Reviews.seatCount.copy(size = ReviewSize(files = 11, filesUnknown = false, changedLines = 5000)))

        assertNull(state.largeChangeText)
        assertTrue(state.canApprove)
    }

    @Test
    fun `exactly 10 files and 500 lines show the guard when the server says not approvable_here`() = runTest(main) {
        opened(Reviews.large.copy(size = ReviewSize(files = 10, filesUnknown = false, changedLines = 500)))

        assertEquals(
            ReviewText(
                DesignR.string.review_large_size,
                listOf(
                    ReviewText(DesignR.plurals.review_queue_files, listOf(10), 10),
                    ReviewText(DesignR.plurals.review_large_lines, listOf(500), 500)
                )
            ),
            state.largeChangeText
        )
        assertFalse(state.canApprove)
    }

    @Test
    fun `a too_large_for_phone refusal shows the guard and reloads`() = runTest(main) {
        approval.sends = listOf(ApproveSend.Answered(ApproveAnswer.TooLarge))
        opened(Reviews.seatCount)

        viewModel.decide(ReviewDecision.APPROVE)
        runCurrent()

        assertEquals(2, source.loads)
        assertEquals(Reviews.seatCount, state.review?.review)
        assertEquals(Reviews.seatCount.size.text(), state.largeChangeText)
        assertFalse(state.canApprove)
        assertTrue(state.canOpenOnWeb)
        assertNull(state.problem)
    }

    @Test
    fun `files_unknown shows lines only`() = runTest(main) {
        opened(Reviews.largeFilesUnknown)

        assertEquals(ReviewText(DesignR.plurals.review_large_lines, listOf(2140), 2140), state.largeChangeText)
    }

    @Test
    fun `a change whose lines the server could not count shows its files only`() = runTest(main) {
        opened(Reviews.large.copy(size = ReviewSize(files = 1, filesUnknown = false, changedLines = 0)))

        assertEquals(ReviewText(DesignR.plurals.review_queue_files, listOf(1), 1), state.largeChangeText)
    }

    @Test
    fun `a resubmission is judged again`() = runTest(main) {
        approval.sends = listOf(ApproveSend.Answered(ApproveAnswer.TooLarge))
        opened(Reviews.seatCount)
        viewModel.decide(ReviewDecision.APPROVE)
        runCurrent()

        source.answer = { shown(Reviews.resubmitted) }
        viewModel.reload()
        runCurrent()

        assertEquals(Reviews.resubmitted, state.review?.review)
        assertNull(state.largeChangeText)
        assertTrue(state.canApprove)
        assertFalse(state.canOpenOnWeb)
    }

    @Test
    fun `the web button turns off once decided`() = runTest(main) {
        opened(Reviews.large)
        val sent = effects()

        viewModel.settleChanges(ChangesOutcome.Sent(Reviews.TASK_ID, NOTICE))
        viewModel.openOnWeb()
        runCurrent()

        assertFalse(state.canOpenOnWeb)
        assertTrue(sent.isEmpty)
    }

    @Test
    fun `the web button opens the review of the task shown`() = runTest(main) {
        opened(Reviews.large)
        val sent = effects()

        viewModel.openOnWeb()
        runCurrent()

        assertEquals(ReviewEffect.OpenOnWeb(Reviews.TASK_ID), sent.tryReceive().getOrNull())
        assertTrue(sent.isEmpty)
    }

    @Test
    fun `the web button asks nothing while Approve stands in its place`() = runTest(main) {
        opened(Reviews.seatCount)
        val sent = effects()

        viewModel.openOnWeb()
        runCurrent()

        assertTrue(sent.isEmpty)
    }

    @Test
    fun `the web button turns off under a conflict notice`() = runTest(main) {
        opened(Reviews.large)

        viewModel.showConflict(ReviewConflict.Resubmitted)

        assertFalse(state.canOpenOnWeb)
        assertTrue(state.approvesElsewhere)
    }

    @Test
    fun `the web button stays on offline, where the browser may still reach the web`() = runTest(main) {
        source.saved = CachedReview(Reviews.large, NOW)
        source.network.value = false
        source.answer = { FakeReviewSource.Answer.Fail(DecisionError.UNREACHABLE) }
        opened(Reviews.large)

        assertTrue(state.isOffline)
        assertTrue(state.canOpenOnWeb)
        assertFalse(state.canRequestChanges)
    }

    private fun TestScope.opened(review: Review) {
        if (source.network.value) source.answer = { shown(review) }
        viewModel.open(Reviews.TASK_ID)
        runCurrent()
    }

    /** Collects what the view model asks of its host, on the test's background scope. */
    private fun TestScope.effects(): Channel<ReviewEffect> {
        val sent = Channel<ReviewEffect>(Channel.UNLIMITED)
        backgroundScope.launch { viewModel.requests.collect { effect -> sent.send(effect) } }
        runCurrent()
        return sent
    }

    private companion object {
        val NOTICE = ChangesRequestedNotice(Reviews.large.identifier, Reviews.large.agent)

        fun shown(review: Review): FakeReviewSource.Answer = FakeReviewSource.Answer.Shown(review, NOW)
    }
}
