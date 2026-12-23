package com.stridelikeaboss.feature.review

import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.auth.ApprovalOutcome
import com.stridelikeaboss.core.auth.ApprovalPrompt
import com.stridelikeaboss.core.data.ApprovalRefusal
import com.stridelikeaboss.core.data.ApproveAnswer
import com.stridelikeaboss.core.data.ApproveSend
import com.stridelikeaboss.core.data.CachedReview
import com.stridelikeaboss.core.data.ChallengeAnswer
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
    private val approval = FakeApprovalSource()
    private val signing = FakeApprovalSigning()
    private val viewModel = model()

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

            assertEquals(listOf(2, 1), review.tileRows(oneColumn = false).map { row -> row.tiles.size })
            assertEquals(listOf(0, 1), review.tileRows(oneColumn = false).map { row -> row.fillers })
            assertEquals(listOf(0, 0, 0), review.tileRows(oneColumn = true).map { row -> row.fillers })
        }

    @Test
    fun `the acceptance tile's label holds its criteria count and the others are their names`() = runTest(main) {
        opened()

        val tiles = review.tileRows(oneColumn = false).flatMap { row -> row.tiles }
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
    fun `Request changes opens the sheet on the review shown`() = runTest(main) {
        val sent = effects(viewModel)
        opened()

        assertEquals(Reviews.FINGERPRINT, state.reviewFingerprint)
        viewModel.decide(ReviewDecision.REQUEST_CHANGES)
        runCurrent()

        val target = ChangesTarget(
            taskId = Reviews.TASK_ID,
            identifier = Reviews.seatCount.identifier,
            title = Reviews.seatCount.title,
            agent = Reviews.seatCount.agent,
            reviewRequestedAt = Reviews.seatCount.reviewRequestedAt,
            findings = review.changesTarget().findings
        )
        assertEquals(ReviewEffect.RequestChanges(target), sent.tryReceive().getOrNull())
    }

    @Test
    fun `changes requested shows its toast and ends the review here`() = runTest(main) {
        opened()
        val notice = ChangesRequestedNotice(Reviews.seatCount.identifier, Reviews.seatCount.agent)

        viewModel.settleChanges(ChangesOutcome.Sent(Reviews.TASK_ID, notice))
        source.answer = { shown(Reviews.seatCount) }
        viewModel.reload()
        runCurrent()

        assertEquals(notice, state.changesRequested)
        assertFalse(state.showsActions)
        assertFalse(state.canApprove)
        assertFalse(state.canRequestChanges)
        assertEquals(1, source.loads)
    }

    @Test
    fun `a request for changes that met a 409 shows Already decided`() = runTest(main) {
        opened()

        val decided = ReviewConflict.AlreadyDecided(by = "Ana", decision = ReviewOutcome.CHANGES_REQUESTED, at = null)
        viewModel.settleChanges(ChangesOutcome.Conflict(Reviews.TASK_ID, decided))

        assertEquals(decided, state.notice?.conflict)
        assertFalse(state.canRequestChanges)
        assertNull(state.changesRequested)
    }

    @Test
    fun `a request for changes that met a 404 says the review is gone`() = runTest(main) {
        opened()

        viewModel.settleChanges(ChangesOutcome.Gone(Reviews.TASK_ID))

        assertTrue(state.unavailable)
        assertNull(state.review)
        assertEquals(ReviewScreenContent.UNAVAILABLE, state.content)
    }

    @Test
    fun `a request for changes on another review is dropped`() = runTest(main) {
        opened()
        val notice = ChangesRequestedNotice("W1", null)

        viewModel.settleChanges(ChangesOutcome.Sent(Reviews.TASK_ID + 1, notice))
        viewModel.settleChanges(ChangesOutcome.Gone(Reviews.TASK_ID + 1))

        assertNull(state.changesRequested)
        assertFalse(state.unavailable)
        assertTrue(state.canRequestChanges)
    }

    @Test
    fun `a review gone while shown closes the sheet`() = runTest(main) {
        val sent = effects(viewModel)
        source.answer = { FakeReviewSource.Answer.Gone }
        opened()

        assertEquals(ReviewEffect.CloseChanges, sent.tryReceive().getOrNull())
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
        val sent = effects(viewModel)
        opened()
        assertTrue(state.canApprove)
        assertTrue(state.canRequestChanges)

        viewModel.showConflict(ReviewConflict.Resubmitted)
        viewModel.decide(ReviewDecision.APPROVE)
        viewModel.decide(ReviewDecision.REQUEST_CHANGES)
        runCurrent()

        assertFalse(state.canApprove)
        assertFalse(state.canRequestChanges)
        assertTrue(sent.isEmpty)
        assertEquals(emptyList<FakeApprovalSource.Challenged>(), approval.challenges)
    }

    @Test
    fun `a review not approvable here can only take changes`() = runTest(main) {
        source.answer = { shown(Reviews.seatCount.copy(approvableHere = false)) }
        opened()

        assertFalse(state.canApprove)
        assertTrue(state.canRequestChanges)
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
    fun `offline the saved copy cannot be approved and says it needs a connection`() = runTest(main) {
        source.saved = CachedReview(Reviews.seatCount, NOW.minus(Duration.ofHours(1)))
        source.network.value = false
        source.answer = { FakeReviewSource.Answer.Fail(DecisionError.UNREACHABLE) }
        opened()

        assertFalse(state.canApprove)
        assertTrue(state.needsConnection)

        source.answer = { shown(Reviews.seatCount) }
        source.network.value = true
        runCurrent()

        assertTrue(state.canApprove)
        assertFalse(state.needsConnection)
    }

    @Test
    fun `back online the copy read offline cannot be decided until the review loads again`() = runTest(main) {
        opened()
        source.network.value = false
        runCurrent()
        val fresh = source.holdNext()

        source.network.value = true
        runCurrent()

        assertFalse(state.canApprove)
        assertFalse(state.canRequestChanges)
        assertEquals(NOW, state.offlineSince)

        fresh.complete(shown(Reviews.seatCount))
        runCurrent()

        assertTrue(state.canApprove)
        assertNull(state.offlineSince)
    }

    @Test
    fun `back online a Reload that overtakes the first load keeps the old copy undecidable`() = runTest(main) {
        opened()
        viewModel.showConflict(ReviewConflict.Resubmitted)
        source.network.value = false
        runCurrent()
        val overtaken = source.holdNext()
        source.network.value = true
        runCurrent()
        val latest = source.holdNext()
        viewModel.reload()
        runCurrent()

        overtaken.complete(shown(Reviews.seatCount))
        runCurrent()

        assertFalse(state.canApprove)
        assertFalse(state.canRequestChanges)

        latest.complete(shown(Reviews.seatCount))
        runCurrent()

        assertTrue(state.canApprove)
    }

    @Test
    fun `changes sent while the review loads again after the outage show no offline banner`() = runTest(main) {
        opened()
        source.network.value = false
        runCurrent()
        val late = source.holdNext()
        source.network.value = true
        runCurrent()

        viewModel.settleChanges(ChangesOutcome.Sent(Reviews.TASK_ID, ChangesRequestedNotice("W2701", "Claude")))
        assertNull(state.offlineSince)

        late.complete(shown(Reviews.seatCount))
        runCurrent()

        assertTrue(state.decided)
        assertNull(state.offlineSince)
    }

    @Test
    fun `an approval ending while the review loads again shows no offline banner`() = runTest(main) {
        opened()
        val sent = approval.holdNext()
        viewModel.decide(ReviewDecision.APPROVE)
        runCurrent()
        source.network.value = false
        runCurrent()
        source.holdNext()
        source.network.value = true
        runCurrent()

        sent.complete(ApproveSend.Answered(ApproveAnswer.Approved))
        runCurrent()

        assertTrue(state.decided)
        assertNull(state.offlineSince)
    }

    @Test
    fun `back online after an approval here shows no offline banner`() = runTest(main) {
        opened()
        viewModel.decide(ReviewDecision.APPROVE)
        runCurrent()
        source.network.value = false
        runCurrent()
        assertEquals(NOW, state.offlineSince)

        source.network.value = true
        runCurrent()

        assertTrue(state.decided)
        assertNull(state.offlineSince)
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

        viewModel.leave(Reviews.TASK_ID, changingConfigurations = false)
        runCurrent()
        gate.complete(shown(Reviews.seatCount))
        runCurrent()

        assertNull(state.review)
        assertEquals(listOf(false), source.shown)
    }

    @Test
    fun `a review opened in another's place stays when the old screen goes`() = runTest(main) {
        opened()

        viewModel.open(Reviews.TASK_ID + 1)
        viewModel.leave(Reviews.TASK_ID, changingConfigurations = false)
        runCurrent()

        assertEquals(Reviews.TASK_ID + 1, state.taskId)
        assertEquals(Reviews.seatCount, review.review)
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

        viewModel.leave(Reviews.TASK_ID, changingConfigurations = true)
        viewModel.open(Reviews.TASK_ID)
        runCurrent()

        assertEquals(1, source.loads)
        assertEquals(Reviews.seatCount, review.review)
    }

    @Test
    fun `Approve asks a challenge for the version shown and shows Approved`() = runTest(main) {
        opened()

        viewModel.decide(ReviewDecision.APPROVE)
        runCurrent()

        assertEquals(
            listOf(
                FakeApprovalSource.Challenged(Reviews.TASK_ID, Reviews.FINGERPRINT, Reviews.seatCount.reviewRequestedAt)
            ),
            approval.challenges
        )
        assertEquals(ApprovedNotice(listOf("W2702", "W2703")), state.approved)
        assertFalse(state.showsActions)
        assertFalse(state.approving)
        assertEquals(listOf(Reviews.TASK_ID), approval.forgotten)
    }

    @Test
    fun `Approve asks with the review's own prompt`() = runTest(main) {
        opened()

        viewModel.decide(ReviewDecision.APPROVE)
        runCurrent()

        assertEquals(listOf("Approve W2701"), signing.prompts.map(ApprovalPrompt::title))
        assertEquals(Reviews.seatCount.title, signing.prompts.single().subtitle)
    }

    @Test
    fun `the buttons are disabled while an approval is on its way`() = runTest(main) {
        val held = approval.holdNext()
        opened()

        viewModel.decide(ReviewDecision.APPROVE)
        runCurrent()
        assertTrue(state.approving)
        assertFalse(state.canApprove)
        viewModel.decide(ReviewDecision.APPROVE)
        runCurrent()
        held.complete(ApproveSend.Answered(ApproveAnswer.Approved))
        runCurrent()

        assertEquals(1, approval.challenges.size)
        assertFalse(state.approving)
    }

    @Test
    fun `a load on its way when the approval lands is dropped`() = runTest(main) {
        opened()
        val late = source.holdNext()
        viewModel.reload()
        runCurrent()

        viewModel.decide(ReviewDecision.APPROVE)
        runCurrent()
        late.complete(shown(Reviews.seatCount.copy(title = "Late")))
        runCurrent()

        assertEquals(Reviews.seatCount.title, review.review.title)
        assertEquals(listOf(true, false), source.shown)
        assertTrue(state.approved != null)
    }

    @Test
    fun `no load runs after an approval`() = runTest(main) {
        opened()
        viewModel.decide(ReviewDecision.APPROVE)
        runCurrent()

        viewModel.reload()
        runCurrent()

        assertEquals(1, source.loads)
    }

    @Test
    fun `a closed prompt changes nothing`() = runTest(main) {
        signing.outcome = ApprovalOutcome.Cancelled
        opened()

        viewModel.decide(ReviewDecision.APPROVE)
        runCurrent()

        assertNull(state.approved)
        assertNull(state.problem)
        assertTrue(state.canApprove)
    }

    @Test
    fun `a review resubmitted since it loaded shows Resubmitted`() = runTest(main) {
        approval.challengeAnswer = { ChallengeAnswer.Refused(ApproveAnswer.Conflict(ReviewConflict.Resubmitted)) }
        opened()

        viewModel.decide(ReviewDecision.APPROVE)
        runCurrent()

        assertEquals(ReviewNotice(ReviewConflict.Resubmitted), state.notice)
        assertEquals(emptyList<FakeApprovalSource.Sent>(), approval.approvals)
    }

    @Test
    fun `a review decided elsewhere shows Already decided`() = runTest(main) {
        val decided = ReviewConflict.AlreadyDecided(by = "Ana", decision = ReviewOutcome.APPROVED, at = null)
        approval.sends = listOf(ApproveSend.Answered(ApproveAnswer.Conflict(decided)))
        opened()

        viewModel.decide(ReviewDecision.APPROVE)
        runCurrent()

        assertEquals(ReviewNotice(decided), state.notice)
        assertEquals(listOf(Reviews.TASK_ID), approval.forgotten)
    }

    @Test
    fun `a 404 on approval shows review unavailable`() = runTest(main) {
        approval.sends = listOf(ApproveSend.Answered(ApproveAnswer.Gone))
        opened()

        viewModel.decide(ReviewDecision.APPROVE)
        runCurrent()

        assertEquals(ReviewScreenContent.UNAVAILABLE, state.content)
    }

    @Test
    fun `too large for a phone shows the guard and reloads`() = runTest(main) {
        approval.sends = listOf(ApproveSend.Answered(ApproveAnswer.TooLarge))
        opened()

        viewModel.decide(ReviewDecision.APPROVE)
        runCurrent()

        assertEquals(RefusedReview(Reviews.seatCount.reviewRequestedAt), state.refused)
        assertEquals(Reviews.seatCount.size.text(), state.largeChangeText)
        assertFalse(state.canApprove)
        assertEquals(2, source.loads)
    }

    @Test
    fun `a plan refusal shows the plan notice until it is closed`() = runTest(main) {
        approval.challengeAnswer = { ChallengeAnswer.Refused(ApproveAnswer.Refused(ApprovalRefusal.PLAN_REQUIRED)) }
        opened()

        viewModel.decide(ReviewDecision.APPROVE)
        runCurrent()
        assertTrue(state.planRequired)

        viewModel.dismissPlan()
        assertFalse(state.planRequired)
    }

    @Test
    fun `an expired challenge shows its message until it is closed`() = runTest(main) {
        approval.sends = listOf(ApproveSend.Answered(ApproveAnswer.Refused(ApprovalRefusal.EXPIRED)))
        opened()

        viewModel.decide(ReviewDecision.APPROVE)
        runCurrent()
        assertEquals(ApproveProblem.EXPIRED.text, state.problemText)
        assertTrue(state.canApprove)

        viewModel.dismissProblem()
        assertNull(state.problemText)
    }

    @Test
    fun `the next tap after a failure asks a new challenge and clears the message`() = runTest(main) {
        approval.sends = listOf(ApproveSend.Unreachable)
        opened()
        viewModel.decide(ReviewDecision.APPROVE)
        runCurrent()
        assertEquals(ApproveProblem.FAILED, state.problem)

        approval.sends = listOf(ApproveSend.Answered(ApproveAnswer.Approved))
        approval.approvals.clear()
        viewModel.decide(ReviewDecision.APPROVE)
        runCurrent()

        assertEquals(2, approval.challenges.size)
        assertEquals(listOf("key-2"), approval.approvals.map(FakeApprovalSource.Sent::key))
        assertNull(state.problem)
    }

    @Test
    fun `Next and See the plans go to the host`() = runTest(main) {
        val sent = effects(viewModel)

        viewModel.next()
        viewModel.seePlans()
        runCurrent()

        assertEquals(ReviewEffect.Next, sent.tryReceive().getOrNull())
        assertEquals(ReviewEffect.SeePlans, sent.tryReceive().getOrNull())
    }

    @Test
    fun `an approval answer for a closed screen is dropped`() = runTest(main) {
        val held = approval.holdNext()
        opened()
        viewModel.decide(ReviewDecision.APPROVE)
        runCurrent()

        viewModel.leave(Reviews.TASK_ID, changingConfigurations = false)
        held.complete(ApproveSend.Answered(ApproveAnswer.Approved))
        runCurrent()

        assertNull(state.approved)
        assertFalse(state.approving)
    }

    private fun model(): ReviewViewModel = ReviewViewModel(
        Lazy { source },
        FIXED_CLOCK,
        ApproveFlow(Lazy { approval }, signing, CountingKeys()),
        ApprovalPrompts(ApplicationProvider.getApplicationContext())
    )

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
