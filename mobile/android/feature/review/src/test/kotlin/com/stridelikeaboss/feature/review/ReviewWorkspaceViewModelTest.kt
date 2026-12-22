package com.stridelikeaboss.feature.review

import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.auth.ApprovalOutcome
import com.stridelikeaboss.core.data.ApproveAnswer
import com.stridelikeaboss.core.data.ApproveSend
import com.stridelikeaboss.core.data.CachedReviewFile
import com.stridelikeaboss.core.data.DecisionError
import com.stridelikeaboss.core.data.Review
import com.stridelikeaboss.core.data.ReviewConflict
import com.stridelikeaboss.core.data.ReviewFileMove
import com.stridelikeaboss.core.data.ReviewFileTarget
import com.stridelikeaboss.core.data.ReviewOutcome
import com.stridelikeaboss.core.designsystem.R as DesignR
import dagger.Lazy
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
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

/** The tablet's workspace over the phone screens' own view models, with fakes only under those. */
@RunWith(AndroidJUnit4::class)
class ReviewWorkspaceViewModelTest {
    // One scheduler for Main and the test body, so runTest drives the view models' scopes.
    private val main = StandardTestDispatcher()
    private val queued = FakeReviewQueue()
    private val reviews = FakeReviewSource()
    private val files = FakeReviewFileSource()
    private val approval = FakeApprovalSource()
    private val signing = FakeApprovalSigning()

    // Built after setMain, whose Main their scopes keep.
    private val queue by lazy { ReviewQueueViewModel(Lazy { queued }, FIXED_CLOCK) }
    private val review by lazy {
        ReviewViewModel(
            Lazy { reviews },
            FIXED_CLOCK,
            ApproveFlow(Lazy { approval }, signing, CountingKeys()),
            ApprovalPrompts(ApplicationProvider.getApplicationContext())
        )
    }
    private val diff by lazy { DiffViewModel(Lazy { files }, Lazy { reviews }) }
    private val viewModel = ReviewWorkspaceViewModel()
    private var following: Job? = null

    private val state: ReviewWorkspaceUiState get() = viewModel.uiState.value
    private val shownFile: Int? get() = state.diff.shownFile?.index

    @Before
    fun setMain() {
        Dispatchers.setMain(main)
    }

    @After
    fun resetMain() {
        Dispatchers.resetMain()
    }

    @Test
    fun `selecting a review shows spec and first file`() = runTest(main) {
        picks(Reviews.TASK_ID)

        assertEquals(Workspaces.review, state.review.review?.review)
        assertTrue(state.showsFile)
        assertEquals(Diffs.heex.path, state.shownPath)
        assertEquals(DiffPageContent.FILE, state.diff.page(0).screen)
        assertEquals(listOf(Diffs.heex.index), files.asked.map { target -> target.index })
    }

    @Test
    fun `a 14-file review can be approved`() = runTest(main) {
        picks(Reviews.TASK_ID, Workspaces.large)

        assertTrue(state.review.canApprove)
        assertNull(state.review.largeChangeText)
        assertFalse(WorkspaceBlock.LARGE_CHANGE in state.headBlocks)
        approve()

        assertEquals(1, approval.approvals.size)
        assertTrue(state.review.decided)
    }

    @Test
    fun `empty queue shows the empty detail`() = runTest(main) {
        queued.answer = { FakeReviewQueue.Answer.Queue(QueuedReviews.queue(emptyList()), NOW) }
        picks(null)

        assertNull(state.picked)
        assertEquals(DesignR.string.review_queue_empty, state.placeholder)
        assertFalse(state.showsReview)
    }

    @Test
    fun `a queue with reviews and none picked asks for a pick`() = runTest(main) {
        picks(null)

        assertEquals(DesignR.string.review_workspace_pick, state.placeholder)
    }

    @Test
    fun `the approval sends no device_class`() = runTest(main) {
        picks(Reviews.TASK_ID, Workspaces.large)
        approve()

        val requestedAt = Workspaces.large.reviewRequestedAt
        assertEquals(
            listOf(FakeApprovalSource.Challenged(Reviews.TASK_ID, Reviews.FINGERPRINT, requestedAt)),
            approval.challenges
        )
        val sent = approval.approvals.single()
        assertEquals(requestedAt to "key-1", sent.requestedAt to sent.key)
        assertEquals(
            listOf(Reviews.TASK_ID, FakeApprovalSource.NONCE, "2026-12-11T09:30:00Z", FakeApprovalSource.SIGNATURE),
            sent.approval.run { listOf(taskId, nonce, reviewRequestedAt, signature) }
        )
    }

    @Test
    fun `Approve asks for a fingerprint or face once, and sends nothing when it is cancelled`() = runTest(main) {
        signing.outcome = ApprovalOutcome.Cancelled
        picks(Reviews.TASK_ID, Workspaces.large)
        approve()

        assertEquals(1, signing.prompts.size)
        assertEquals(emptyList<FakeApprovalSource.Sent>(), approval.approvals)
        assertFalse(state.review.decided)
        assertTrue(state.review.canApprove)
    }

    @Test
    fun `approvable_here false keeps Approve off`() = runTest(main) {
        picks(Reviews.TASK_ID, Reviews.large)
        approve()

        assertFalse(state.review.canApprove)
        assertTrue(state.review.approvesElsewhere)
        assertTrue(WorkspaceBlock.LARGE_CHANGE in state.headBlocks)
        assertEquals(0, signing.prompts.size)
    }

    @Test
    fun `approvable_here false still lets the person request changes and open the web`() = runTest(main) {
        picks(Reviews.TASK_ID, Reviews.large)

        assertTrue(state.review.canRequestChanges)
        assertTrue(state.review.canOpenOnWeb)
    }

    @Test
    fun `a small change with approvable_here false keeps Approve off too`() = runTest(main) {
        picks(Reviews.TASK_ID, Workspaces.review.copy(approvableHere = false))

        assertFalse(state.review.canApprove)
        assertFalse(state.showsApprovalNote)
    }

    @Test
    fun `the server's refusal of the size turns the guard on in the workspace`() = runTest(main) {
        approval.sends = listOf(ApproveSend.Answered(ApproveAnswer.TooLarge))
        picks(Reviews.TASK_ID, Workspaces.large)
        approve()

        assertFalse(state.review.canApprove)
        assertTrue(WorkspaceBlock.LARGE_CHANGE in state.headBlocks)
        assertFalse(state.showsApprovalNote)
    }

    @Test
    fun `a review someone else decided has no biometric line`() = runTest(main) {
        approval.sends = listOf(
            ApproveSend.Answered(
                ApproveAnswer.Conflict(ReviewConflict.AlreadyDecided("Ana", ReviewOutcome.APPROVED, null))
            )
        )
        picks(Reviews.TASK_ID)
        assertTrue(state.showsApprovalNote)

        approve()

        assertTrue(WorkspaceBlock.CONFLICT in state.headBlocks)
        assertFalse(state.showsApprovalNote)
    }

    @Test
    fun `a decided review stays picked with its toast`() = runTest(main) {
        picks(Reviews.TASK_ID)
        approve()
        queued.answer = { FakeReviewQueue.Answer.Queue(QueuedReviews.queue(QueuedReviews.all.drop(1)), NOW) }
        queued.changes.emit(Unit)
        runCurrent()

        assertEquals(Reviews.TASK_ID, state.picked)
        assertEquals(Workspaces.review, state.review.review?.review)
        assertEquals(ApprovedNotice(listOf("W2702", "W2703")), state.review.approved)
        assertTrue(WorkspaceBlock.APPROVED in state.headBlocks)
        assertFalse(state.review.showsActions)
    }

    @Test
    fun `a decided review keeps its file after the network comes back`() = runTest(main) {
        picks(Reviews.TASK_ID)
        approve()

        files.answer = { FakeReviewFileSource.Answer.Gone }
        reviews.network.value = false
        files.network.value = false
        runCurrent()
        reviews.network.value = true
        files.network.value = true
        runCurrent()

        assertEquals(1, files.asked.size)
        assertEquals(DiffPageContent.FILE, state.diff.page(0).screen)
    }

    @Test
    fun `a file never shown before the decision says it is gone`() = runTest(main) {
        picks(Reviews.TASK_ID)
        approve()
        files.answer = { FakeReviewFileSource.Answer.Gone }

        diff.next()
        runCurrent()

        assertEquals(DiffPageContent.GONE, state.diff.page(1).screen)
        diff.previous()
        runCurrent()
        assertEquals(DiffPageContent.FILE, state.diff.page(0).screen)
    }

    @Test
    fun `an answer that comes after the decision keeps the file shown`() = runTest(main) {
        files.saved[Diffs.heex.index] = CachedReviewFile(Diffs.heex, NOW)
        files.answer = { FakeReviewFileSource.Answer.Fail(DecisionError.UNREACHABLE) }
        picks(Reviews.TASK_ID)
        val late = files.holdNext()
        diff.showFile(Diffs.heex.path)
        runCurrent()
        approve()

        late.complete(FakeReviewFileSource.Answer.Gone)
        runCurrent()

        assertEquals(DiffPageContent.FILE, state.diff.page(0).screen)
    }

    @Test
    fun `changes requested keep the review, its file and its toast`() = runTest(main) {
        picks(Reviews.TASK_ID)
        val notice = ChangesRequestedNotice("W2701", "Claude")

        review.settleChanges(ChangesOutcome.Sent(Reviews.TASK_ID, notice))
        runCurrent()

        assertEquals(notice, state.review.changesRequested)
        assertTrue(WorkspaceBlock.CHANGES_REQUESTED in state.headBlocks)
        assertFalse(state.showsApprovalNote)
        assertEquals(DiffPageContent.FILE, state.diff.page(0).screen)
    }

    @Test
    fun `another pick never shows the review picked before`() = runTest(main) {
        picks(Reviews.TASK_ID)
        val held = reviews.holdNext()

        picks(OTHER)
        assertEquals(OTHER, state.picked)
        assertNull(state.review.review)
        assertFalse(state.showsFile)

        held.complete(FakeReviewSource.Answer.Shown(OTHER_REVIEW, NOW))
        runCurrent()
        assertEquals(OTHER_REVIEW, state.review.review?.review)
    }

    @Test
    fun `a pick whose review has not opened yet shows nothing of the one before`() = runTest(main) {
        picks(Reviews.TASK_ID)

        following?.cancel()
        following = follows(backgroundScope, OTHER)
        runCurrent()

        assertEquals(OTHER, state.picked)
        assertNull(state.review.review)
        assertNull(state.diff.taskId)
    }

    @Test
    fun `a review with no stored diff shows its spec and no file`() = runTest(main) {
        picks(Reviews.TASK_ID, Reviews.noDiffs)

        assertTrue(state.showsReview)
        assertFalse(state.showsFile)
        assertNull(state.shownPath)
        assertEquals(emptyList<Int>(), files.asked.map { target -> target.index })
    }

    @Test
    fun `a row of the spec's file list shows that file`() = runTest(main) {
        picks(Reviews.TASK_ID)

        viewModel.openFile(ReviewFile(Reviews.TASK_ID, 3), review, diff)
        runCurrent()

        assertEquals("test/kanban/organizations_test.exs", state.shownPath)
        assertEquals(3, files.asked.last().index)
    }

    @Test
    fun `a row of another review's list changes nothing`() = runTest(main) {
        picks(Reviews.TASK_ID)

        viewModel.openFile(ReviewFile(OTHER, 3), review, diff)
        runCurrent()

        assertEquals(Diffs.heex.index, shownFile)
    }

    @Test
    fun `the same files keep the one shown when the review is fetched again`() = runTest(main) {
        picks(Reviews.TASK_ID)
        diff.next()
        runCurrent()

        reviews.answer = { FakeReviewSource.Answer.Shown(Workspaces.review, NOW.plusSeconds(60)) }
        review.reload()
        runCurrent()

        assertEquals(1, state.diff.page)
        assertEquals(2, files.asked.size)
    }

    @Test
    fun `new files keep the shown one by its path`() = runTest(main) {
        picks(Reviews.TASK_ID)
        diff.showFile(ORGANIZATIONS)
        runCurrent()

        val moved = Workspaces.review.copy(
            filesVersion = "v2",
            files = listOf(
                Reviews.file(0, "lib/new.ex", 1, 0, flagged = false),
                Reviews.file(1, "lib/other.ex", 1, 0, flagged = false),
                Reviews.file(2, ORGANIZATIONS, 24, 0, flagged = false)
            )
        )
        reviews.answer = { FakeReviewSource.Answer.Shown(moved, NOW) }
        review.reload()
        runCurrent()

        assertEquals(ORGANIZATIONS, state.shownPath)
        assertEquals("v2" to 2, files.asked.last().let { target -> target.filesVersion to target.index })
    }

    @Test
    fun `files a 409 replaced never come back from the review shown`() = runTest(main) {
        val moved = ReviewFileTarget(Reviews.TASK_ID, 5, "v2", Diffs.heex.path)
        files.answer = {
            FakeReviewFileSource.Answer.Shown(
                Diffs.heex.copy(index = 5, filesVersion = "v2"),
                ReviewFileMove(moved, listOf(Reviews.file(5, Diffs.heex.path, 1, 0, flagged = false)))
            )
        }
        picks(Reviews.TASK_ID)
        assertEquals("v2", state.diff.filesVersion)

        reviews.network.value = false
        runCurrent()

        assertTrue(state.review.isOffline)
        assertEquals(1, files.asked.size)
        assertEquals("v2", state.diff.filesVersion)
    }

    @Test
    fun `new files without the shown path show the first`() = runTest(main) {
        picks(Reviews.TASK_ID)
        diff.showFile(ORGANIZATIONS)
        runCurrent()

        val moved = Workspaces.review.copy(
            filesVersion = "v2",
            files = listOf(Reviews.file(0, "lib/new.ex", 1, 0, flagged = false))
        )
        reviews.answer = { FakeReviewSource.Answer.Shown(moved, NOW) }
        review.reload()
        runCurrent()

        assertEquals("lib/new.ex", state.shownPath)
    }

    @Test
    fun `unfolding shows the file open on the phone beside its spec`() = runTest(main) {
        reviews.answer = { FakeReviewSource.Answer.Shown(Workspaces.review, NOW) }
        review.open(Reviews.TASK_ID)
        diff.enter(Reviews.TASK_ID)
        diff.open(Reviews.TASK_ID, 3)
        runCurrent()

        picks(Reviews.TASK_ID)
        diff.enter(Reviews.TASK_ID)
        diff.leave(Reviews.TASK_ID, changingConfigurations = false)
        runCurrent()

        assertEquals(3, shownFile)
        assertEquals(Workspaces.review, state.review.review?.review)
        assertEquals(1, reviews.loads - LOADS_OF_THE_FILE_SCREEN)
    }

    @Test
    fun `folding keeps the file chosen in the workspace for the file screen`() = runTest(main) {
        picks(Reviews.TASK_ID)
        diff.enter(Reviews.TASK_ID)
        viewModel.openFile(ReviewFile(Reviews.TASK_ID, 3), review, diff)
        runCurrent()

        diff.enter(Reviews.TASK_ID)
        diff.open(Reviews.TASK_ID, 3)
        diff.leave(Reviews.TASK_ID, changingConfigurations = false)
        following?.cancel()
        runCurrent()

        assertEquals(3, diff.uiState.value.shownFile?.index)
        assertEquals(listOf(2, 3), files.asked.map { target -> target.index })
    }

    @Test
    fun `an unfolded device is refused as the phone was while the server says so`() = runTest(main) {
        reviews.answer = { FakeReviewSource.Answer.Shown(Reviews.large, NOW) }
        review.open(Reviews.TASK_ID)
        runCurrent()

        picks(Reviews.TASK_ID, Reviews.large)

        assertEquals(ReviewWorkspaceLayout.SIDE_BY_SIDE, state.layout(TABLET_DP, 1f))
        assertFalse(state.review.canApprove)
    }

    @Test
    fun `leaving the workspace keeps nothing of the review`() = runTest(main) {
        picks(Reviews.TASK_ID)

        following?.cancel()
        viewModel.leave(changingConfigurations = false)

        assertEquals(ReviewWorkspaceUiState(), state)
    }

    @Test
    fun `turning the tablet keeps the review and the file shown`() = runTest(main) {
        picks(Reviews.TASK_ID)
        diff.next()
        runCurrent()

        following?.cancel()
        viewModel.leave(changingConfigurations = true)
        picks(Reviews.TASK_ID)

        assertEquals(1, state.diff.page)
        assertEquals(Workspaces.review, state.review.review?.review)
        assertEquals(1, reviews.loads)
    }

    /** Shows [taskId] as the workspace's route does, the server answering [shown] for it. */
    private fun TestScope.picks(taskId: Int?, shown: Review = Workspaces.review) {
        if (taskId == Reviews.TASK_ID) reviews.answer = { FakeReviewSource.Answer.Shown(shown, NOW) }
        if (queued.loads == 0) queue.start()
        following?.cancel()
        following = follows(backgroundScope, taskId)
        taskId?.let(review::open)
        runCurrent()
    }

    private fun follows(scope: CoroutineScope, taskId: Int?): Job =
        scope.launch { viewModel.follow(queue, review, diff, taskId) }

    private fun TestScope.approve() {
        review.decide(ReviewDecision.APPROVE)
        runCurrent()
    }

    private companion object {
        const val OTHER = 2694
        const val ORGANIZATIONS = "lib/kanban/organizations.ex"
        const val TABLET_DP = 891f

        /** The file screen reads the review itself when the cache holds none. */
        const val LOADS_OF_THE_FILE_SCREEN = 1
        val OTHER_REVIEW = Workspaces.review.copy(taskId = OTHER, identifier = "W2694")
    }
}
