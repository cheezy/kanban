package com.stridelikeaboss.feature.review

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.data.CachedReview
import com.stridelikeaboss.core.data.DecisionError
import com.stridelikeaboss.core.data.Review
import com.stridelikeaboss.core.data.ReviewConflict
import com.stridelikeaboss.core.data.ReviewExploratoryResult
import com.stridelikeaboss.core.data.ReviewOutcome
import com.stridelikeaboss.core.data.ReviewSection
import com.stridelikeaboss.core.designsystem.R as DesignR
import dagger.Lazy
import java.time.Duration
import java.util.Locale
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

/** The Review screen's view model over a fake source. */
@RunWith(AndroidJUnit4::class)
class ReviewViewModelTest {
    // One scheduler for Main and the test body, so runTest drives the view model's scope.
    private val main = StandardTestDispatcher()
    private val source = FakeReviewSource()
    private val viewModel = ReviewViewModel(Lazy { source }, FIXED_CLOCK)

    private val state: ReviewUiState get() = viewModel.uiState.value
    private val review: ReviewContent get() = requireNotNull(state.review) { "no review shown" }

    @Before
    fun setMain() {
        Dispatchers.setMain(main)
    }

    @After
    fun resetMain() {
        Dispatchers.resetMain()
    }

    @Test
    fun `shows 3 of 4 passed with the failed note`() = runTest(main) {
        opened()

        assertEquals(4, review.tiles.size)
        assertEquals(3, review.passed)
        assertEquals(listOf(Reviews.FAILED_NOTE), review.failedNotes)
        assertEquals(ReviewText(DesignR.plurals.review_passed, listOf("3", 4), 4), review.passedText(Locale.US))
    }

    @Test
    fun `the passed count is written in the locale's digits`() = runTest(main) {
        opened()

        val passed = review.passedText(Locale.forLanguageTag("ar-EG"))

        assertEquals(listOf<Any>("٣", 4), passed.args)
    }

    @Test
    fun `tiles go two to a row with a filler beside a lone one, and one to a row at the largest sizes`() =
        runTest(main) {
            source.answer = { shown(Reviews.seatCount.copy(verdicts = Reviews.seatCount.verdicts.drop(1))) }
            opened()

            assertEquals(listOf(2, 1), review.tileRows(largest = false).map { row -> row.tiles.size })
            assertEquals(listOf(0, 1), review.tileRows(largest = false).map { row -> row.fillers })
            assertEquals(listOf(0, 0, 0), review.tileRows(largest = true).map { row -> row.fillers })
        }

    @Test
    fun `the acceptance tile's label holds its criteria count and the others are their names`() = runTest(main) {
        opened()

        val tiles = review.tileRows(largest = false).flatMap { row -> row.tiles }
        val acceptance = tiles.first { tile -> tile.criteria != null }
        val counted = acceptance.label(Locale.US)
        assertEquals(DesignR.string.review_tile_label, counted.resource)
        assertEquals(acceptance.name, counted.args.first())
        assertEquals(ReviewText(DesignR.string.review_criteria_count, listOf("4", 4)), counted.args[1])
        val other = tiles.first { tile -> tile.criteria == null }
        assertEquals(other.name, other.label(Locale.US))
    }

    @Test
    fun `a line divides project checks from pitfalls only when pitfalls show`() = runTest(main) {
        opened()
        assertTrue(review.checksDivided)

        val noPitfalls = Reviews.seatCount.verdicts.filterNot { verdict -> verdict.section == ReviewSection.PITFALLS }
        source.answer = { shown(Reviews.seatCount.copy(verdicts = noPitfalls)) }
        viewModel.reload()
        runCurrent()

        assertFalse(review.checksDivided)
    }

    @Test
    fun `the bar is pinned under a shown review below the largest sizes`() = runTest(main) {
        opened()

        assertTrue(state.pinsBar(largest = false))
        assertFalse(state.pinsBar(largest = true))
        assertFalse(state.copy(review = null).pinsBar(largest = false))
    }

    @Test
    fun `orders flagged files first`() = runTest(main) {
        opened()

        assertEquals("lib/kanban_web/live/org_live/admin.html.heex", review.files.first().file.path)
        assertEquals(listOf(true, false, false, false, false, false), review.files.map { row -> row.file.flagged })
        assertTrue(review.hasFlaggedFiles)
    }

    @Test
    fun `409 already decided shows who decided`() = runTest(main) {
        opened()

        viewModel.showConflict(
            ReviewConflict.AlreadyDecided("Sam Rivera", ReviewOutcome.APPROVED, NOW.minus(Duration.ofMinutes(2)))
        )

        val notice = requireNotNull(state.notice)
        assertEquals(ReviewText(DesignR.string.review_already_decided), notice.title)
        assertEquals(ReviewText(DesignR.string.review_decided_approved, listOf("Sam Rivera")), notice.message)
        assertEquals("2 minutes ago", notice.decidedText(state.now, Locale.ENGLISH))
        assertFalse(notice.reloads)
    }

    @Test
    fun `409 already decided by nobody named says someone decided`() = runTest(main) {
        opened()

        viewModel.showConflict(ReviewConflict.AlreadyDecided(null, ReviewOutcome.APPROVED, null))

        val notice = requireNotNull(state.notice)
        assertEquals(ReviewText(DesignR.string.review_decided_someone), notice.message)
        assertNull(notice.decidedText(state.now, Locale.ENGLISH))
    }

    @Test
    fun `409 resubmitted asks to reload`() = runTest(main) {
        opened()

        viewModel.showConflict(ReviewConflict.Resubmitted)
        val notice = requireNotNull(state.notice)
        assertEquals(ReviewText(DesignR.string.review_resubmitted), notice.title)
        assertEquals(ReviewText(DesignR.string.review_resubmitted_hint), notice.message)
        assertTrue(notice.reloads)

        viewModel.reload()
        runCurrent()
        assertNull(state.notice)
        assertEquals(2, source.loads)
    }

    @Test
    fun `no structured exploratory block shows See notes on the web`() = runTest(main) {
        opened()

        assertEquals(
            ReviewResult(ReviewText(DesignR.string.review_see_notes_on_web), ReviewTone.QUIET, strong = false),
            review.exploratoryResult()
        )
    }

    @Test
    fun `an exploratory block with no findings says so`() = runTest(main) {
        source.answer = { shown(Reviews.seatCount.copy(exploratory = ReviewExploratoryResult(0, false))) }
        opened()

        assertEquals(
            ReviewResult(ReviewText(DesignR.string.review_no_findings), ReviewTone.QUIET, strong = false),
            review.exploratoryResult()
        )
    }

    @Test
    fun `an exploratory block with findings counts them in the quiet ink`() = runTest(main) {
        source.answer = { shown(Reviews.seatCount.copy(exploratory = ReviewExploratoryResult(2, false))) }
        opened()

        assertEquals(
            ReviewResult(ReviewText(DesignR.plurals.review_findings, listOf(2), 2), ReviewTone.QUIET, strong = false),
            review.exploratoryResult()
        )
    }

    @Test
    fun `keeps the fingerprint and files version`() = runTest(main) {
        val deciding = ReviewViewModel(Lazy { source }, FIXED_CLOCK, actionsBuilt = true)
        val sent = effects(deciding)
        deciding.open(Reviews.TASK_ID)
        runCurrent()

        assertEquals(Reviews.FINGERPRINT, deciding.uiState.value.reviewFingerprint)
        assertEquals(Reviews.FILES_VERSION, deciding.uiState.value.filesVersion)
        deciding.decide(ReviewDecision.APPROVE)
        runCurrent()
        assertEquals(
            ReviewEffect.Decide(
                ReviewDecisionRequest(
                    Reviews.TASK_ID,
                    ReviewDecision.APPROVE,
                    Reviews.FINGERPRINT,
                    Reviews.FILES_VERSION
                )
            ),
            sent.tryReceive().getOrNull()
        )
    }

    @Test
    fun `a file with no stored diff shows no counts and does not open`() = runTest(main) {
        val sent = effects(viewModel)
        opened()

        val image = review.files.last()
        assertNull(image.file.index)
        assertFalse(image.opens)
        assertNull(image.addedText(Locale.ENGLISH))
        assertNull(image.removedText(Locale.ENGLISH))
        viewModel.openFile(image)
        runCurrent()
        assertTrue(sent.isEmpty)
    }

    @Test
    fun `a review with no files leaves the files section out`() = runTest(main) {
        source.answer = { shown(Reviews.seatCount.copy(files = emptyList())) }
        opened()

        assertEquals(emptyList<ReviewFileRow>(), review.files)
        assertFalse(review.hasFlaggedFiles)
        assertFalse(ReviewSectionKind.FILES in review.sections)
        assertTrue(ReviewSectionKind.CHECKS in review.sections)
    }

    @Test
    fun `when no file has a stored diff every file is listed flagged first and none opens`() = runTest(main) {
        val sent = effects(viewModel)
        source.answer = { shown(Reviews.noDiffs) }
        opened()

        assertEquals(6, review.files.size)
        assertEquals("lib/kanban_web/live/org_live/admin.html.heex", review.files.first().file.path)
        assertEquals(emptyList<ReviewFileRow>(), review.files.filter { row -> row.opens || row.showsCounts })
        review.files.forEach(viewModel::openFile)
        runCurrent()
        assertTrue(sent.isEmpty)
    }

    @Test
    fun `a flagged file opens at its place in the stored diffs`() = runTest(main) {
        val sent = effects(viewModel)
        opened()

        val flagged = review.files.first()
        assertEquals("+9", flagged.addedText(Locale.ENGLISH))
        assertEquals("−3", flagged.removedText(Locale.ENGLISH))
        viewModel.openFile(flagged)
        runCurrent()
        assertEquals(ReviewEffect.OpenFile(ReviewFile(Reviews.TASK_ID, 2)), sent.tryReceive().getOrNull())
    }

    @Test
    fun `a 404 shows review unavailable`() = runTest(main) {
        source.answer = { FakeReviewSource.Answer.Gone }
        opened()

        assertTrue(state.unavailable)
        assertNull(state.review)
        assertEquals(ReviewScreenContent.UNAVAILABLE, state.content)
    }

    @Test
    fun `buttons are disabled while a notice shows`() = runTest(main) {
        val deciding = ReviewViewModel(Lazy { source }, FIXED_CLOCK, actionsBuilt = true)
        val sent = effects(deciding)
        deciding.open(Reviews.TASK_ID)
        runCurrent()
        assertTrue(deciding.uiState.value.canApprove)
        assertTrue(deciding.uiState.value.canRequestChanges)

        deciding.showConflict(ReviewConflict.Resubmitted)
        deciding.decide(ReviewDecision.APPROVE)
        deciding.decide(ReviewDecision.REQUEST_CHANGES)
        runCurrent()

        assertFalse(deciding.uiState.value.canApprove)
        assertFalse(deciding.uiState.value.canRequestChanges)
        assertTrue(sent.isEmpty)
    }

    @Test
    fun `the buttons stay disabled until the decision flow is built`() = runTest(main) {
        opened()

        assertFalse(state.canApprove)
        assertFalse(state.canRequestChanges)
    }

    @Test
    fun `a review not approvable here can only take changes`() = runTest(main) {
        source.answer = { shown(Reviews.seatCount.copy(approvableHere = false)) }
        val deciding = ReviewViewModel(Lazy { source }, FIXED_CLOCK, actionsBuilt = true)
        deciding.open(Reviews.TASK_ID)
        runCurrent()

        assertFalse(deciding.uiState.value.canApprove)
        assertTrue(deciding.uiState.value.canRequestChanges)
    }

    @Test
    fun `offline shows the cached copy and reloads when online`() = runTest(main) {
        val saved = NOW.minus(Duration.ofHours(1))
        source.saved = CachedReview(Reviews.seatCount, saved)
        source.network.value = false
        source.answer = { FakeReviewSource.Answer.Fail(DecisionError.UNREACHABLE) }
        opened()

        assertEquals(Reviews.seatCount, review.review)
        assertTrue(state.isOffline)
        assertEquals(saved, state.offlineSince)

        source.answer = { shown(Reviews.seatCount) }
        source.network.value = true
        runCurrent()

        assertEquals(2, source.loads)
        assertFalse(state.isOffline)
        assertNull(state.offlineSince)
        assertEquals(NOW, state.fetchedAt)
    }

    @Test
    fun `offline with nothing saved says so`() = runTest(main) {
        source.network.value = false
        source.answer = { FakeReviewSource.Answer.Fail(DecisionError.UNREACHABLE) }
        opened()

        assertEquals(ReviewScreenContent.NOTHING_SAVED, state.content)
    }

    @Test
    fun `a failed reload keeps the review shown`() = runTest(main) {
        opened()
        source.answer = { FakeReviewSource.Answer.Fail(DecisionError.REFUSED) }

        viewModel.reload()
        runCurrent()

        assertEquals(Reviews.seatCount, review.review)
        assertTrue(state.lastLoadFailed)
        assertEquals(NOW, state.offlineSince)
    }

    @Test
    fun `an answer for a closed screen is dropped`() = runTest(main) {
        val gate = source.holdNext()
        viewModel.open(Reviews.TASK_ID)
        runCurrent()

        viewModel.leave(changingConfigurations = false)
        gate.complete(shown(Reviews.seatCount))
        runCurrent()

        assertNull(state.review)
        assertEquals(listOf(false), source.shown)
    }

    @Test
    fun `only the latest load's answer shows`() = runTest(main) {
        val first = source.holdNext()
        viewModel.open(Reviews.TASK_ID)
        runCurrent()
        source.answer = { shown(Reviews.seatCount.copy(title = "Newer")) }

        viewModel.reload()
        runCurrent()
        first.complete(shown(Reviews.seatCount))
        runCurrent()

        assertEquals("Newer", review.review.title)
        assertEquals(listOf(true, false), source.shown)
    }

    @Test
    fun `a new configuration keeps the review`() = runTest(main) {
        opened()

        viewModel.leave(changingConfigurations = true)
        viewModel.open(Reviews.TASK_ID)
        runCurrent()

        assertEquals(1, source.loads)
        assertEquals(Reviews.seatCount, review.review)
    }

    private fun TestScope.opened() {
        viewModel.open(Reviews.TASK_ID)
        runCurrent()
    }

    /** Collects what [model] asks of its host, on the test's background scope. */
    private fun TestScope.effects(model: ReviewViewModel): Channel<ReviewEffect> {
        val sent = Channel<ReviewEffect>(Channel.UNLIMITED)
        backgroundScope.launch { model.requests.collect { effect -> sent.send(effect) } }
        return sent
    }

    private companion object {

        fun shown(review: Review): FakeReviewSource.Answer = FakeReviewSource.Answer.Shown(review, NOW)
    }
}
