package com.stridelikeaboss.feature.review

import androidx.compose.ui.test.assertHasNoClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollToNode
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.data.CachedReview
import com.stridelikeaboss.core.data.Review
import com.stridelikeaboss.core.data.ReviewCriteria
import com.stridelikeaboss.core.data.ReviewExploratoryResult
import com.stridelikeaboss.core.data.ReviewFindings
import com.stridelikeaboss.core.data.ReviewLoad
import com.stridelikeaboss.core.data.ReviewProjectChecks
import com.stridelikeaboss.core.data.ReviewSection
import com.stridelikeaboss.core.data.ReviewSource
import com.stridelikeaboss.core.data.ReviewVerdictResult
import com.stridelikeaboss.core.data.ReviewedFile
import com.stridelikeaboss.core.designsystem.StrideTheme
import java.time.Clock
import java.time.Instant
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

    private fun showReview() {
        val viewModel = ReviewViewModel({ OneReview }, Clock.fixed(NOW, ZoneOffset.UTC))
        compose.setContent {
            StrideTheme(darkTheme = false) {
                ReviewRoute(viewModel, TASK_ID, onOpenFile = { file -> opened += file }, onDecide = {})
            }
        }
        compose.waitForIdle()
    }

    /** Answers every load with the one review below, always online. */
    private object OneReview : ReviewSource {
        override suspend fun load(taskId: Int, show: (Review, Instant) -> Boolean): ReviewLoad {
            show(REVIEW, NOW)
            return ReviewLoad.Loaded
        }

        override suspend fun cached(taskId: Int): CachedReview? = null

        override fun online(): Flow<Boolean> = flowOf(true)
    }

    private companion object {
        const val TASK_ID = 2701
        const val FLAGGED_INDEX = 2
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
            holdsUp = emptyList()
        )
    }
}
