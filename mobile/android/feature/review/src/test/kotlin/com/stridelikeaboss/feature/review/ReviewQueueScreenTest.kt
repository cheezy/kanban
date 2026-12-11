package com.stridelikeaboss.feature.review

import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeDown
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.StrideTheme
import java.time.Duration
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** What the queue shows and reads out in each state, and the pull that fetches it again. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h1400dp-xxhdpi")
class ReviewQueueScreenTest {
    @get:Rule
    val compose = createComposeRule()

    private var refreshes = 0

    @Before
    fun checks() {
        compose.enableAccessibilityChecks()
    }

    @Test
    fun `the rows show in the queue's order under the waiting line`() {
        show(ROWS)

        compose.onNodeWithText("3 waiting on you").assertIsDisplayed()
        val titles = QueuedReviews.all.mapNotNull { review -> review.decision.title }
        val tops = titles.map { title ->
            compose.onNodeWithText(title, useUnmergedTree = true).fetchSemanticsNode().boundsInRoot.top
        }
        assertEquals(tops.sorted(), tops)
    }

    @Test
    fun `a row shows its file count and size label, and none for unknown files`() {
        show(ROWS)

        compose.onNodeWithText("4 files", useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithText("14 files", useUnmergedTree = true).assertIsDisplayed()
        compose.onAllNodesWithText("files", substring = true, useUnmergedTree = true).assertCountEquals(2)
        compose.onNodeWithText("Too large to approve on a phone", useUnmergedTree = true).assertIsDisplayed()
    }

    @Test
    @Config(qualifiers = "w1280dp-h900dp-xhdpi")
    fun `the tablet column's rows read as one each, with one All passed pill for a review that passed every section`() {
        show(ROWS, wide = true)

        compose.onAllNodes(hasContentDescription("All passed")).assertCountEquals(1)
        compose.onAllNodes(hasContentDescription("Acceptance", substring = true)).assertCountEquals(2)
        compose.onNode(hasText("W2694", substring = true) and hasContentDescription("All passed")).assertIsDisplayed()
        compose.onNode(hasText("W2694", substring = true) and hasText("14 files", substring = true)).assertIsDisplayed()
        compose.onNode(
            hasText("W2694", substring = true) and hasText("Too large to approve on a phone", substring = true)
        )
            .assertIsDisplayed()
    }

    @Test
    fun `the empty queue says no reviews are waiting, with no waiting line`() {
        show(ReviewQueueUiState(fetchedAt = NOW, hasAnswer = true))

        compose.onNodeWithTag(ReviewQueueTags.EMPTY).assertIsDisplayed()
        compose.onNodeWithText("No reviews are waiting for you.").assertIsDisplayed()
        compose.onAllNodes(hasText("waiting on you", substring = true)).assertCountEquals(0)
    }

    @Test
    fun `loading reads as one label`() {
        show(ReviewQueueUiState())

        compose.onNodeWithContentDescription("Loading the review queue").assertIsDisplayed()
        compose.onNodeWithTag(ReviewQueueTags.LOADING).assertIsDisplayed()
    }

    @Test
    fun `offline shows the cached rows under the banner with their fetch time`() {
        show(ROWS.copy(fetchedAt = NOW.minus(Duration.ofHours(2)), online = false))

        compose.onNodeWithText("Offline · showing what you had at 8:00", substring = true).assertIsDisplayed()
        compose.onNodeWithText("Add seat count to org admin page", useUnmergedTree = true).assertIsDisplayed()
    }

    @Test
    fun `offline with nothing saved says so`() {
        show(ReviewQueueUiState(online = false))

        compose.onNodeWithTag(ReviewQueueTags.NOTHING_SAVED).assertIsDisplayed()
    }

    @Test
    fun `pulling the list down fetches the queue again`() {
        show(ROWS)

        compose.onNodeWithTag(ReviewQueueTags.LIST).performTouchInput { swipeDown() }
        compose.waitForIdle()

        assertEquals(1, refreshes)
    }

    @Test
    @Config(qualifiers = "w1280dp-h900dp-xhdpi")
    fun `the tablet column names the pane as a heading beside the waiting count, and the workspace asks for a pick`() {
        show(ROWS, wide = true)

        compose.onNode(hasText("Review") and isHeading()).assertIsDisplayed()
        compose.onNodeWithText("3 waiting on you").assertIsDisplayed()
        compose.onNodeWithText("Pick a review to see its spec beside its diff.").assertIsDisplayed()
    }

    @Test
    @Config(qualifiers = "w1280dp-h900dp-xhdpi")
    fun `the tablet workspace repeats the empty sentence when nothing waits`() {
        show(ReviewQueueUiState(fetchedAt = NOW, hasAnswer = true), wide = true)

        compose.onNodeWithTag(ReviewQueueTags.WORKSPACE).assertIsDisplayed()
        compose.onAllNodesWithText("No reviews are waiting for you.").assertCountEquals(2)
    }

    private fun show(state: ReviewQueueUiState, wide: Boolean = false) {
        compose.setContent {
            StrideTheme(darkTheme = false) {
                ReviewQueueScreen(state = state, wide = wide, onRefresh = { refreshes += 1 }, timeZone = UTC)
            }
        }
    }

    private companion object {
        val UTC: TimeZone = TimeZone.getTimeZone("UTC")
        val ROWS = ReviewQueueUiState(
            rows = QueuedReviews.all.map { review -> ReviewQueueRow.of(review, NOW) },
            fetchedAt = NOW,
            hasAnswer = true
        )
    }
}
