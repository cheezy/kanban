package com.stridelikeaboss.feature.review

import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertHasNoClickAction
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotFocused
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performTextInput
import androidx.lifecycle.SavedStateHandle
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.auth.ApprovalChallenge
import com.stridelikeaboss.core.auth.ApprovalOutcome
import com.stridelikeaboss.core.auth.ApprovalPrompt
import com.stridelikeaboss.core.auth.ApprovalSigning
import com.stridelikeaboss.core.auth.SignInResult
import com.stridelikeaboss.core.auth.SignedApproval
import com.stridelikeaboss.core.data.ApprovalSource
import com.stridelikeaboss.core.data.ApproveAnswer
import com.stridelikeaboss.core.data.ApproveSend
import com.stridelikeaboss.core.data.CachedReview
import com.stridelikeaboss.core.data.ChallengeAnswer
import com.stridelikeaboss.core.data.ChangesAnswer
import com.stridelikeaboss.core.data.ChangesSend
import com.stridelikeaboss.core.data.ChangesSource
import com.stridelikeaboss.core.data.Review
import com.stridelikeaboss.core.data.ReviewCriteria
import com.stridelikeaboss.core.data.ReviewExploratoryResult
import com.stridelikeaboss.core.data.ReviewFindings
import com.stridelikeaboss.core.data.ReviewLoad
import com.stridelikeaboss.core.data.ReviewProjectChecks
import com.stridelikeaboss.core.data.ReviewSection
import com.stridelikeaboss.core.data.ReviewSize
import com.stridelikeaboss.core.data.ReviewSource
import com.stridelikeaboss.core.data.ReviewVerdictResult
import com.stridelikeaboss.core.data.ReviewedFile
import com.stridelikeaboss.core.designsystem.StrideTheme
import java.time.Clock
import java.time.Instant
import java.time.OffsetDateTime
import java.time.ZoneOffset
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flowOf
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** The review on a device, with a real view model, opening a file as a person taps it. */
@RunWith(AndroidJUnit4::class)
class ReviewScreenTest {
    @get:Rule
    val compose = createComposeRule()

    private val opened = mutableListOf<ReviewFile>()
    private var nexts = 0
    private val webs = mutableListOf<Int>()

    @Before
    fun checks() {
        compose.enableAccessibilityChecks()
    }

    @Test
    fun opensAFlaggedFileFromTheFilesList() {
        showReview()

        val flagged = hasContentDescription("admin.html.heex", substring = true)
        compose.onNodeWithTag(ReviewTags.LIST).performScrollToNode(flagged)
        compose.onNode(flagged).performClick()
        compose.waitForIdle()

        assertEquals(listOf(ReviewFile(TASK_ID, FLAGGED_INDEX)), opened)
    }

    @Test
    fun aFileWithNoStoredDiffDoesNotOpen() {
        showReview()

        val image = hasContentDescription("seats.png", substring = true)
        compose.onNodeWithTag(ReviewTags.LIST).performScrollToNode(image)
        compose.onNode(image).assertHasNoClickAction()
        assertEquals(emptyList<ReviewFile>(), opened)
    }

    @Test
    fun approvingShowsApprovedAndNextGoesOn() {
        showReview()

        compose.onNodeWithTag(ReviewTags.APPROVE).performClick()
        compose.waitUntil(TIMEOUT_MS) {
            compose.onAllNodesWithTag(ReviewTags.APPROVED).fetchSemanticsNodes().isNotEmpty()
        }
        compose.onNodeWithText("Approved.").assertIsDisplayed()
        compose.onNodeWithTag(ReviewTags.NEXT).performClick()
        compose.waitForIdle()

        assertEquals(1, nexts)
    }

    @Test
    fun requestsChangesFromAReview() {
        showReview()

        compose.onNodeWithTag(ReviewTags.REQUEST_CHANGES).performClick()
        compose.waitUntil(TIMEOUT_MS) {
            compose.onAllNodesWithTag(ReviewTags.CHANGES_FIELD).fetchSemanticsNodes().isNotEmpty()
        }
        compose.onNodeWithTag(ReviewTags.CHANGES_FIELD).assertIsNotFocused()
        compose.onNodeWithTag(ReviewTags.CHANGES_FIELD).performTextInput("Cover the empty seat list.")
        compose.onNodeWithTag(ReviewTags.CHANGES_SEND).performClick()
        // The sheet's window closes as the toast comes; polling while both are on screen missed the toast (W2843).
        compose.waitForIdle()
        compose.waitUntil(TIMEOUT_MS) {
            compose.onAllNodesWithTag(ReviewTags.CHANGES_SENT).fetchSemanticsNodes().isNotEmpty()
        }

        compose.onNodeWithText("Changes requested. W2701 is waiting for Claude to pick up the changes.")
            .assertIsDisplayed()
        assertEquals(listOf("Cover the empty seat list."), RequestedSource.notes)
        compose.onNodeWithTag(ReviewTags.NEXT).performClick()
        compose.waitForIdle()
        assertEquals(1, nexts)
    }

    @Test
    fun aChangeTooLargeForAPhoneOpensItsReviewOnTheWeb() {
        showReview(REVIEW.copy(approvableHere = false, size = ReviewSize(31, false, 2140)))

        compose.onAllNodesWithTag(ReviewTags.APPROVE).assertCountEquals(0)
        compose.onNodeWithText("Approve on tablet or web").performClick()
        compose.waitForIdle()

        assertEquals(listOf(TASK_ID), webs)
    }

    private fun showReview(review: Review = REVIEW) {
        val source = OneReview(review)
        val viewModel = ReviewViewModel(
            { source },
            Clock.fixed(NOW, ZoneOffset.UTC),
            ApproveFlow({ ApprovedSource }, SignedAtOnce) { "key-1" },
            ApprovalPrompts(ApplicationProvider.getApplicationContext())
        )
        val changes = RequestChangesViewModel(
            RequestChangesFlow({ RequestedSource }) { "key-1" },
            { source },
            SavedStateHandle()
        )
        RequestedSource.notes.clear()
        compose.setContent {
            StrideTheme(darkTheme = false) {
                ReviewRoute(
                    viewModel,
                    changes,
                    DiffViewModel({ error("the review opens no file here") }, { source }),
                    ReviewQueueViewModel({ error("the review reads no queue here") }, Clock.fixed(NOW, ZoneOffset.UTC)),
                    TASK_ID,
                    covered = false,
                    onOpenFile = { file -> opened += file },
                    onNext = { nexts += 1 },
                    onShow = {},
                    onSeePlans = {},
                    onOpenOnWeb = { taskId -> webs += taskId }
                )
            }
        }
        compose.waitForIdle()
    }

    /** Requests every change it is sent, keeping the notes. */
    private object RequestedSource : ChangesSource {
        val notes = mutableListOf<String>()

        override suspend fun requestChanges(
            taskId: Int,
            reviewRequestedAt: OffsetDateTime?,
            notes: String,
            idempotencyKey: String
        ): ChangesSend {
            this.notes += notes
            return ChangesSend.Answered(ChangesAnswer.Requested)
        }

        override suspend fun forget(taskId: Int) = Unit
    }

    /** Issues every challenge and approves every approval. */
    private object ApprovedSource : ApprovalSource {
        override suspend fun challenge(
            taskId: Int,
            reviewFingerprint: String,
            reviewRequestedAt: OffsetDateTime?
        ): ChallengeAnswer =
            ChallengeAnswer.Issued(ApprovalChallenge("nonce-1", taskId, "2026-12-11T09:30:00Z", "approve", "1"))

        override suspend fun approve(
            approval: SignedApproval,
            reviewRequestedAt: OffsetDateTime?,
            idempotencyKey: String
        ): ApproveSend = ApproveSend.Answered(ApproveAnswer.Approved)

        override suspend fun forget(taskId: Int) = Unit
    }

    /** Signs with no prompt: the system prompt has its own test in core:auth. */
    private object SignedAtOnce : ApprovalSigning {
        override suspend fun sign(
            prompt: ApprovalPrompt,
            signIn: suspend () -> SignInResult,
            challenge: suspend () -> ApprovalChallenge
        ): ApprovalOutcome {
            val issued = challenge()
            return ApprovalOutcome.Signed(
                SignedApproval(issued.taskId, issued.nonce, issued.reviewRequestedAt, "signature-1")
            )
        }
    }

    /** Answers every load with [review], always online. */
    private class OneReview(private val review: Review) : ReviewSource {
        override suspend fun load(taskId: Int, show: (Review, Instant) -> Boolean): ReviewLoad {
            show(review, NOW)
            return ReviewLoad.Loaded
        }

        override suspend fun cached(taskId: Int): CachedReview? = null

        override fun online(): Flow<Boolean> = flowOf(true)
    }

    private companion object {
        const val TASK_ID = 2701
        const val FLAGGED_INDEX = 2
        const val TIMEOUT_MS = 10_000L
        val NOW: Instant = Instant.parse("2026-12-11T10:00:00Z")

        val REVIEW = Review(
            taskId = TASK_ID,
            identifier = "W2701",
            title = "Add seat count to org admin page",
            priority = "critical",
            agent = "Claude",
            minutesSpent = 38,
            goal = null,
            summary = "Shows the seats used and the seats left on the admin page.",
            verdicts = listOf(
                ReviewVerdictResult(ReviewSection.ACCEPTANCE_CRITERIA, "passed", null),
                ReviewVerdictResult(ReviewSection.TESTING_STRATEGY, "passed", null),
                ReviewVerdictResult(ReviewSection.PATTERNS, "passed", null),
                ReviewVerdictResult(ReviewSection.PITFALLS, "passed", null)
            ),
            criteria = ReviewCriteria(met = 4, count = 4),
            securityFindings = ReviewFindings(critical = 0, important = 0, minor = 0),
            projectChecks = ReviewProjectChecks(met = 5, notMet = 0, notApplicable = 1),
            exploratory = ReviewExploratoryResult(count = null, seeNotesOnWeb = true),
            files = listOf(
                ReviewedFile(
                    index = 0,
                    path = "lib/kanban/organizations.ex",
                    additions = 24,
                    deletions = 0,
                    flagged = false
                ),
                ReviewedFile(
                    index = FLAGGED_INDEX,
                    path = "lib/kanban_web/live/org_live/admin.html.heex",
                    additions = 9,
                    deletions = 3,
                    flagged = true
                ),
                ReviewedFile(
                    index = null,
                    path = "priv/static/images/seats.png",
                    additions = null,
                    deletions = null,
                    flagged = false
                )
            ),
            filesVersion = "v1-2026-12-11T09:30:00Z",
            reviewFingerprint = "3f9a1c0e6b2d4f8a",
            approvableHere = true,
            holdsUp = emptyList(),
            reviewRequestedAt = OffsetDateTime.parse("2026-12-11T09:30:00Z"),
            size = ReviewSize(files = 3, filesUnknown = false, changedLines = 36)
        )
    }
}
