package com.stridelikeaboss.feature.review

import android.view.Window
import android.view.WindowManager
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.lifecycle.SavedStateHandle
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.StrideTheme
import dagger.Lazy
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** A foldable that opens or closes swaps the phone's screens for the workspace over the same view models. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w1192dp-h1700dp-xhdpi")
class ReviewHandoverTest {
    @get:Rule
    val compose = createComposeRule()

    private enum class Showing { PHONE, WORKSPACE, OTHER_PICK, NONE }

    private val models = ReviewRouteModels()
    private val reviews = models.reviews
    private val approval = models.approval
    private val review = models.review
    private val changes = models.changes
    private var diff = models.diff
    private val workspace = models.workspace

    private var showing by mutableStateOf(Showing.PHONE)
    private val ended = mutableListOf<Int>()
    private val nexts = mutableListOf<Int>()
    private val shownFiles = mutableListOf<Pair<Int, Int?>>()
    private var window: Window? = null

    @Test
    fun `unfolding keeps the review the phone showed, with no second load`() {
        start(Showing.PHONE)

        turnTo(Showing.WORKSPACE)

        compose.onNodeWithTag(ReviewWorkspaceTags.SPEC).assertIsDisplayed()
        compose.onNodeWithTag(DiffTags.PAGER).assertIsDisplayed()
        assertEquals(1, reviews.loads)
    }

    @Test
    fun `unfolding keeps the decided review and its toast`() {
        start(Showing.PHONE)
        compose.onNodeWithTag(ReviewTags.APPROVE).performClick()
        compose.waitForIdle()

        turnTo(Showing.WORKSPACE)

        compose.onNodeWithTag(ReviewTags.APPROVED).assertIsDisplayed()
        compose.onAllNodesWithTag(ReviewWorkspaceTags.APPROVAL_NOTE).assertCountEquals(0)
        assertEquals(1, approval.approvals.size)
    }

    @Test
    fun `folding keeps the decided review and its toast, and does not end it`() {
        start(Showing.WORKSPACE)
        approve()

        turnTo(Showing.PHONE)

        compose.onNodeWithTag(ReviewTags.APPROVED).assertIsDisplayed()
        assertEquals(emptyList<Int>(), ended)
    }

    @Test
    fun `folding and unfolding keep the Request changes draft`() {
        start(Showing.PHONE)
        compose.onNodeWithTag(ReviewTags.REQUEST_CHANGES).performClick()
        compose.waitForIdle()
        compose.runOnIdle { changes.type(DRAFT) }

        turnTo(Showing.WORKSPACE)
        assertEquals(DRAFT, changes.uiState.value.text)
        turnTo(Showing.PHONE)
        assertEquals(DRAFT, changes.uiState.value.text)
    }

    @Test
    fun `the workspace tells the shell the file chosen`() {
        start(Showing.WORKSPACE)
        assertEquals(listOf(Reviews.TASK_ID to null), shownFiles)

        chooseTests()

        assertEquals(Reviews.TASK_ID to TESTS_INDEX, shownFiles.last())
    }

    @Test
    fun `an open sheet has the shell show its review, and a closed one the file again`() {
        start(Showing.WORKSPACE)
        chooseTests()

        compose.runOnIdle { review.decide(ReviewDecision.REQUEST_CHANGES) }
        compose.waitForIdle()
        assertEquals(Reviews.TASK_ID to null, shownFiles.last())
        compose.runOnIdle { changes.dismiss() }
        compose.waitForIdle()

        assertEquals(Reviews.TASK_ID to TESTS_INDEX, shownFiles.last())
    }

    @Test
    fun `a sheet open through a fold and unfold keeps the file`() {
        start(Showing.WORKSPACE)
        chooseTests()
        compose.runOnIdle { review.decide(ReviewDecision.REQUEST_CHANGES) }
        compose.waitForIdle()
        compose.runOnIdle { changes.type(DRAFT) }

        turnTo(Showing.PHONE)
        turnTo(Showing.WORKSPACE)

        assertEquals(TESTS_INDEX, diff.uiState.value.shownFile?.index)
        assertEquals(DRAFT, changes.uiState.value.text)
        assertTrue(changes.uiState.value.open)
    }

    @Test
    fun `a sheet cancelled while folded keeps the file for the workspace`() {
        start(Showing.WORKSPACE)
        chooseTests()
        cancelWhileFolded()

        turnTo(Showing.WORKSPACE)

        assertEquals(TESTS_INDEX, diff.uiState.value.shownFile?.index)
        assertEquals(Reviews.TASK_ID to TESTS_INDEX, shownFiles.last())
    }

    @Test
    fun `a sheet cancelled while folded keeps nothing when no file was picked`() {
        start(Showing.WORKSPACE)

        cancelWhileFolded()

        assertNull(diff.uiState.value.taskId)
    }

    @Test
    fun `a review left after its sheet was cancelled leaves none of its files behind`() {
        start(Showing.WORKSPACE)
        chooseTests()
        cancelWhileFolded()

        turnTo(Showing.NONE)

        assertNull(diff.uiState.value.taskId)
    }

    @Test
    fun `a decided review keeps its file through a fold and unfold`() {
        start(Showing.WORKSPACE)
        chooseTests()
        approve()

        turnTo(Showing.PHONE)
        turnTo(Showing.WORKSPACE)

        assertEquals(TESTS_INDEX, diff.uiState.value.shownFile?.index)
        assertEquals(Reviews.TASK_ID to null, shownFiles.last())
    }

    @Test
    fun `the phone's review keeps no file when nothing is being decided`() {
        start(Showing.WORKSPACE)
        chooseTests()

        turnTo(Showing.PHONE)

        assertNull(diff.uiState.value.taskId)
    }

    @Test
    fun `a decided review folded and left leaves none of its files behind`() {
        start(Showing.WORKSPACE)
        compose.runOnIdle { diff.open(Reviews.TASK_ID, TESTS_INDEX) }
        approve()

        turnTo(Showing.PHONE)
        turnTo(Showing.NONE)

        assertNull(diff.uiState.value.taskId)
    }

    @Test
    fun `a file an ended process left goes with the phone's review`() {
        endedOnTests()
        start(Showing.PHONE)

        turnTo(Showing.NONE)

        assertFalse(diff.hasPicked(Reviews.TASK_ID))
    }

    @Test
    fun `a file an ended process left shows once the phone unfolds`() {
        endedOnTests()
        start(Showing.PHONE)

        turnTo(Showing.WORKSPACE)

        assertEquals(TESTS_INDEX, diff.uiState.value.shownFile?.index)
    }

    @Test
    fun `a file an ended process left stays behind a sheet opened folded`() {
        endedOnTests()
        start(Showing.PHONE)
        compose.runOnIdle { review.decide(ReviewDecision.REQUEST_CHANGES) }
        compose.waitForIdle()

        turnTo(Showing.WORKSPACE)

        assertEquals(TESTS_INDEX, diff.uiState.value.shownFile?.index)
    }

    @Test
    fun `the window stays out of screenshots across the fold, and not after it`() {
        start(Showing.PHONE)
        turnTo(Showing.WORKSPACE)
        assertTrue(isSecure())

        turnTo(Showing.NONE)
        assertFalse(isSecure())
    }

    @Test
    fun `leaving the workspace forgets the review`() {
        start(Showing.WORKSPACE)

        turnTo(Showing.NONE)

        assertNull(review.uiState.value.review)
        assertNull(diff.uiState.value.taskId)
        assertNull(workspace.uiState.value.picked)
    }

    @Test
    fun `leaving Review after a decision says that review ended`() {
        start(Showing.WORKSPACE)
        approve()

        turnTo(Showing.NONE)

        assertEquals(listOf(Reviews.TASK_ID), ended)
    }

    @Test
    fun `an undecided review ends nothing when left, nor does a decided one left for another pick`() {
        start(Showing.WORKSPACE)
        turnTo(Showing.NONE)
        turnTo(Showing.WORKSPACE)
        approve()
        turnTo(Showing.OTHER_PICK)

        assertEquals(emptyList<Int>(), ended)
    }

    @Test
    fun `the toast's Next names the review it leaves`() {
        start(Showing.WORKSPACE)
        approve()

        compose.onNodeWithTag(ReviewTags.NEXT).performClick()
        compose.waitForIdle()

        assertEquals(listOf(Reviews.TASK_ID), nexts)
    }

    private fun approve() {
        compose.onNodeWithTag(ReviewTags.APPROVE).performClick()
        compose.waitForIdle()
    }

    /** The app comes back from a process that ended with the review's tests picked in the workspace. */
    private fun endedOnTests() {
        val saved = SavedStateHandle()
        KeptFile(Reviews.TASK_ID, opened = null, shown = TESTS_INDEX).keep(saved)
        diff = DiffViewModel(Lazy { FakeReviewFileSource() }, Lazy { reviews }, saved)
    }

    /** Shows the review's tests in the workspace, as a tap on their row does. */
    private fun chooseTests() {
        compose.runOnIdle { diff.showFile(Reviews.seatCount.files[TESTS_INDEX].path) }
        compose.waitForIdle()
    }

    /** Opens Request changes in the workspace, folds, and cancels it on the phone's review. */
    private fun cancelWhileFolded() {
        compose.runOnIdle { review.decide(ReviewDecision.REQUEST_CHANGES) }
        compose.waitForIdle()
        turnTo(Showing.PHONE)
        compose.runOnIdle { changes.dismiss() }
        compose.waitForIdle()
    }

    private fun turnTo(next: Showing) {
        showing = next
        compose.waitForIdle()
    }

    private fun isSecure(): Boolean =
        checkNotNull(window).attributes.flags and WindowManager.LayoutParams.FLAG_SECURE != 0

    private fun start(first: Showing) {
        showing = first
        compose.setContent {
            window = LocalContext.current.activity()?.window
            StrideTheme(darkTheme = false) {
                when (showing) {
                    Showing.PHONE -> ReviewRoute(
                        review,
                        changes,
                        diff,
                        models.queue,
                        Reviews.TASK_ID,
                        covered = false,
                        onOpenFile = {},
                        onNext = {},
                        onShow = {},
                        onSeePlans = {},
                        onOpenOnWeb = {}
                    )

                    Showing.WORKSPACE -> Workspace(Reviews.TASK_ID)

                    Showing.OTHER_PICK -> Workspace(OTHER)

                    Showing.NONE -> Unit
                }
            }
        }
        compose.waitForIdle()
    }

    @Composable
    private fun Workspace(picked: Int) {
        ReviewWorkspaceRoute(
            models.queue,
            review,
            changes,
            diff,
            workspace,
            picked,
            covered = false,
            navigator = navigator
        )
    }

    private val navigator = object : ReviewWorkspaceNavigator {
        override fun pick(taskId: Int) = Unit

        override fun next(taskId: Int) {
            nexts += taskId
        }

        override fun ended(taskId: Int) {
            ended += taskId
        }

        override fun showsFile(taskId: Int, index: Int?) {
            shownFiles += taskId to index
        }

        override fun seePlans() = Unit

        override fun openOnWeb(taskId: Int) = Unit
    }

    private companion object {
        const val OTHER = 2694
        const val TESTS_INDEX = 3
        const val DRAFT = "Count the members in the context."
    }
}
