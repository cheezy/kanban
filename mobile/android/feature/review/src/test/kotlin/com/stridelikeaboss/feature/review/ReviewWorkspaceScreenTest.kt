package com.stridelikeaboss.feature.review

import androidx.compose.material3.adaptive.HingeInfo
import androidx.compose.material3.adaptive.Posture
import androidx.compose.material3.adaptive.WindowAdaptiveInfo
import androidx.compose.material3.adaptive.currentWindowAdaptiveInfoV2
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.hasTextExactly
import androidx.compose.ui.test.isSelected
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeLeft
import androidx.compose.ui.test.swipeRight
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.data.ReviewSize
import com.stridelikeaboss.core.designsystem.StrideTheme
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** Where the workspace puts the spec, the file and the buttons, what it says of a decision, and what a tap or a swipe sends. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w1192dp-h1700dp-xhdpi")
class ReviewWorkspaceScreenTest {
    @get:Rule
    val compose = createComposeRule()

    private val sent = mutableListOf<Any>()

    @Before
    fun checks() {
        compose.enableAccessibilityChecks()
    }

    @Test
    fun `the queue, the spec and the file stand beside each other, the buttons at the header's end`() {
        show(Workspaces.picked)

        val queue = bounds(ReviewQueueTags.LIST)
        val spec = bounds(ReviewWorkspaceTags.SPEC)
        val file = bounds(DiffTags.PAGER)
        assertTrue(queue.right <= spec.left)
        assertTrue(spec.right <= file.left)
        assertEquals(spec.top, file.top)
        assertTrue(bounds(ReviewWorkspaceTags.HEADER_ACTIONS).bottom <= spec.top)
        assertTrue(bounds(ReviewWorkspaceTags.HEADER_ACTIONS).right > spec.right)
    }

    @Test
    fun `the footer runs across the workspace at its foot, the approval's note at its end`() {
        show(Workspaces.picked)

        val workspace = bounds(ReviewWorkspaceTags.WORKSPACE)
        val footer = bounds(ReviewWorkspaceTags.FOOTER)
        assertEquals(workspace.left to workspace.right, footer.left to footer.right)
        assertEquals(workspace.bottom, footer.bottom)
        assertTrue(maxOf(bounds(ReviewWorkspaceTags.SPEC).bottom, bounds(DiffTags.PAGER).bottom) <= footer.top)
        val note = bounds(ReviewWorkspaceTags.APPROVAL_NOTE)
        assertEquals((footer.right - 24.dp).value, note.right.value, 1f)
        assertTrue(note.top >= footer.top)
    }

    @Test
    fun `the footer reads each key before what it does, J and K as one`() {
        show(Workspaces.picked)

        val hints = listOf(
            listOf("J", "K", "next and previous task"),
            listOf("F", "next file"),
            listOf("A", "approve"),
            listOf("R", "request changes")
        )
        val missing = hints.filter { hint ->
            compose.onAllNodes(SemanticsMatcher.expectValue(SemanticsProperties.Text, hint.map(::AnnotatedString)))
                .fetchSemanticsNodes().size != 1
        }
        assertEquals(emptyList<List<String>>(), missing)
    }

    @Test
    fun `the header's buttons show their keys, which TalkBack leaves out`() {
        show(Workspaces.picked)

        val keys = hasAnyAncestor(hasTestTag(ReviewWorkspaceTags.HEADER_ACTIONS)) and (hasText("R") or hasText("A"))
        compose.onAllNodes(keys).assertCountEquals(0)
        compose.onNodeWithTag(ReviewTags.APPROVE).assert(hasTextExactly("Approve"))
        compose.onNodeWithTag(ReviewTags.REQUEST_CHANGES).assert(hasTextExactly("Request changes"))
    }

    @Test
    fun `with nothing picked there is no footer`() {
        show(Workspaces.empty)

        compose.onAllNodesWithTag(ReviewWorkspaceTags.FOOTER).assertCountEquals(0)
    }

    @Test
    @Config(qualifiers = UPRIGHT)
    fun `held upright the queue stays, with the spec above the file and the buttons under the header`() {
        show(Workspaces.picked)

        assertTrue(bounds(ReviewQueueTags.LIST).right <= bounds(ReviewWorkspaceTags.STACKED).left)
        assertTrue(bounds(ReviewTags.TITLE).bottom <= bounds(ReviewWorkspaceTags.HEADER_ACTIONS).top)
        assertTrue(bounds(ReviewWorkspaceTags.HEADER_ACTIONS).bottom <= bounds(ReviewTags.SUMMARY).top)
        compose.onNodeWithTag(ReviewWorkspaceTags.STACKED).performScrollToNode(hasTestTag(ReviewWorkspaceTags.FOOTER))
        assertTrue(bounds(DiffTags.HEADER).bottom <= bounds(ReviewWorkspaceTags.FOOTER).top)
        compose.onAllNodesWithTag(DiffTags.PAGER).assertCountEquals(0)
    }

    @Test
    @Config(qualifiers = "w1192dp-h6000dp-xhdpi")
    fun `at the largest text the buttons follow the spec, before the file and the footer`() {
        RuntimeEnvironment.setFontScale(1.5f)
        show(Workspaces.picked)

        assertTrue(bounds(ReviewTags.INLINE_ACTIONS).bottom <= bounds(DiffTags.HEADER).top)
        assertTrue(bounds(DiffTags.HEADER).bottom <= bounds(ReviewWorkspaceTags.FOOTER).top)
        compose.onAllNodesWithTag(ReviewWorkspaceTags.HEADER_ACTIONS).assertCountEquals(0)
    }

    @Test
    fun `the file column has no Next file, Previous file or Back button`() {
        show(Workspaces.picked)

        compose.onAllNodesWithTag(DiffTags.ACTION_BAR).assertCountEquals(0)
        compose.onAllNodes(hasText("Next file") or hasText("Previous file")).assertCountEquals(0)
        compose.onAllNodesWithTag(DiffTags.BACK).assertCountEquals(0)
    }

    @Test
    fun `one row of the queue is picked, and a tap on another picks it`() {
        show(Workspaces.picked)

        compose.onAllNodes(isSelected() and hasText("W2701", substring = true)).assertCountEquals(1)
        compose.onAllNodes(isSelected() and hasText("W2694", substring = true)).assertCountEquals(0)
        compose.onNode(hasText("W2694", substring = true)).performClick()
        assertEquals(listOf<Any>(2694), sent)
    }

    @Test
    fun `the file list marks the file shown, and a tap on another row asks for it`() {
        show(Workspaces.picked)

        compose.onAllNodes(hasTestTag(ReviewTags.FILE_ROW) and isSelected()).assertCountEquals(1)
        compose.onNode(hasContentDescription("admin.html.heex", substring = true) and hasTestTag(ReviewTags.FILE_ROW))
            .assertIsSelected()
        compose.onNode(hasContentDescription("organizations_test.exs", substring = true)).performClick()
        assertEquals(listOf<Any>("test/kanban/organizations_test.exs"), sent)
    }

    @Test
    fun `a swipe across the file column shows the next file's page`() {
        show(Workspaces.picked)

        compose.onNodeWithTag(DiffTags.PAGER).performTouchInput { swipeLeft() }
        compose.waitForIdle()

        assertEquals(1, sent.last())
    }

    @Test
    @Config(qualifiers = UPRIGHT)
    fun `held upright a swipe on the file turns it, and one on the spec does not`() {
        show(Workspaces.picked)

        compose.onNodeWithTag(ReviewTags.SUMMARY).performTouchInput { swipeLeft() }
        compose.waitForIdle()
        assertEquals(emptyList<Any>(), sent)

        compose.onNodeWithTag(DiffTags.HEADER).performTouchInput { swipeLeft() }
        compose.onNodeWithTag(DiffTags.HEADER).performTouchInput { swipeRight() }
        compose.waitForIdle()
        assertEquals(listOf<Any>("next", "previous"), sent)
    }

    @Test
    @Config(qualifiers = UPRIGHT)
    fun `held upright TalkBack turns the file with two actions of its own`() {
        show(Workspaces.picked)

        val actions = compose.onNodeWithTag(ReviewWorkspaceTags.STACKED).fetchSemanticsNode().config
            .getOrNull(SemanticsActions.CustomActions).orEmpty()
        assertEquals(listOf("Next file", "Previous file"), actions.map { action -> action.label })
        compose.runOnIdle { actions.first().action() }
        compose.waitForIdle()
        assertEquals(listOf<Any>("next"), sent)
    }

    @Test
    @Config(qualifiers = UPRIGHT_SHORT)
    fun `held upright a turned page starts at the file's top, however it was turned`() {
        var state by mutableStateOf(Workspaces.picked.copy(diff = Workspaces.picked.diff.copy(page = 1)))
        showing({ state })
        compose.onNodeWithTag(ReviewTags.TITLE).assertIsDisplayed()

        state = state.copy(diff = state.diff.copy(page = 0))
        compose.waitForIdle()

        compose.onNodeWithTag(DiffTags.HEADER).assertIsDisplayed()
        compose.onAllNodesWithTag(ReviewTags.TITLE).assertCountEquals(0)
    }

    @Test
    @Config(qualifiers = UPRIGHT_SHORT)
    fun `held upright another version of the files, back at its first page, leaves the spec where it was`() {
        var state by mutableStateOf(Workspaces.picked.copy(diff = Workspaces.picked.diff.copy(page = 1)))
        showing({ state })

        state = state.copy(diff = state.diff.copy(page = 0, filesVersion = "another"))
        compose.waitForIdle()

        compose.onNodeWithTag(ReviewTags.TITLE).assertIsDisplayed()
    }

    @Test
    fun `a large change the server lets this device approve shows no notice and keeps Approve`() {
        show(Workspaces.picked.copy(review = Workspaces.picked.review.copy(review = ReviewContent(Workspaces.large))))

        compose.onAllNodesWithTag(ReviewTags.LARGE).assertCountEquals(0)
        compose.onNodeWithTag(ReviewTags.APPROVE).assertIsEnabled().performClick()
        assertEquals(listOf<Any>(ReviewDecision.APPROVE), sent)
    }

    @Test
    fun `where approvable_here is false the notice names the size and Approve is not offered`() {
        show(Workspaces.elsewhere)

        compose.onNodeWithTag(ReviewTags.LARGE).assertIsDisplayed()
        compose.onAllNodesWithTag(ReviewTags.APPROVE).assertCountEquals(0)
        compose.onAllNodesWithTag(ReviewWorkspaceTags.APPROVAL_NOTE).assertCountEquals(0)
        compose.onNodeWithTag(ReviewTags.OPEN_ON_WEB).assertIsEnabled().performClick()
        assertEquals(listOf<Any>("web"), sent)
    }

    @Test
    fun `where approvable_here is false a small change is not approved here either`() {
        val small = Workspaces.review.copy(
            approvableHere = false,
            size = ReviewSize(files = 1, filesUnknown = false, changedLines = 4)
        )
        show(Workspaces.picked.copy(review = Workspaces.picked.review.copy(review = ReviewContent(small))))

        compose.onAllNodesWithTag(ReviewTags.APPROVE).assertCountEquals(0)
        compose.onNodeWithTag(ReviewTags.REQUEST_CHANGES).assertIsEnabled()
    }

    @Test
    fun `a decided review keeps its spec and file under the toast, and its biometric line goes`() {
        var state by mutableStateOf(Workspaces.picked)
        showing({ state })
        compose.onNodeWithText(NOTE).assertIsDisplayed()

        state = Workspaces.decided
        compose.waitForIdle()

        compose.onNodeWithTag(ReviewTags.APPROVED).assertIsDisplayed()
        compose.onAllNodes(hasText(NOTE)).assertCountEquals(0)
        compose.onNodeWithTag(ReviewWorkspaceTags.SPEC).assertIsDisplayed()
        compose.onNodeWithTag(DiffTags.PAGER).assertIsDisplayed()
        compose.onNodeWithTag(ReviewTags.NEXT).performClick()
        assertEquals(listOf<Any>("toast"), sent)
    }

    @Test
    fun `a decided review offers neither decision again`() {
        show(Workspaces.decided)

        compose.onAllNodesWithTag(ReviewTags.APPROVE).assertCountEquals(0)
        compose.onAllNodesWithTag(ReviewTags.REQUEST_CHANGES).assertCountEquals(0)
    }

    @Test
    fun `offline neither decision can be made`() {
        show(Workspaces.picked.copy(review = Workspaces.picked.review.copy(online = false)))

        compose.onNodeWithTag(ReviewTags.APPROVE).assertIsNotEnabled()
        compose.onNodeWithTag(ReviewTags.REQUEST_CHANGES).assertIsNotEnabled()
    }

    @Test
    fun `an empty queue says so in the workspace`() {
        show(Workspaces.empty)

        compose.onNodeWithText("No reviews are waiting for you.").assertIsDisplayed()
        compose.onAllNodesWithTag(ReviewWorkspaceTags.SPEC).assertCountEquals(0)
    }

    @Test
    fun `a review no longer the person's says so beside the queue`() {
        val gone = ReviewUiState(taskId = Reviews.TASK_ID, unavailable = true, now = NOW)
        show(ReviewWorkspaceUiState(picked = Reviews.TASK_ID, review = gone))

        compose.onNodeWithTag(ReviewTags.UNAVAILABLE).assertIsDisplayed()
        compose.onNodeWithTag(ReviewQueueTags.LIST).assertIsDisplayed()
    }

    @Test
    fun `a criterion reads its status word before its text`() {
        show(Workspaces.elsewhere)

        val rows = compose.onAllNodesWithTag(ReviewWorkspaceTags.CRITERION)
        rows.assertCountEquals(3)
        rows[0].assert(hasContentDescription("Met"))
        rows[1].assert(hasContentDescription("Not met") and hasText("Organizations context", substring = true))
        rows[2].assert(hasContentDescription("Not assessed"))
    }

    @Test
    @Config(qualifiers = "w841dp-h900dp-xhdpi")
    fun `an unfolded foldable keeps the queue and puts the spec above the file`() {
        show(Workspaces.picked)

        compose.onNodeWithTag(ReviewQueueTags.LIST).assertIsDisplayed()
        compose.onNodeWithTag(ReviewWorkspaceTags.STACKED).assertIsDisplayed()
    }

    @Test
    fun `a half-open foldable keeps the queue and the review to their sides of the hinge`() {
        showing({ Workspaces.picked }) { halfOpen() }

        assertTrue(bounds(ReviewQueueTags.LIST).right <= HINGE_LEFT.dp)
        assertTrue(bounds(ReviewWorkspaceTags.WORKSPACE).left >= HINGE_RIGHT.dp)
    }

    @Test
    @Config(qualifiers = "w613dp-h841dp-420dpi")
    fun `half open on a table the workspace keeps its queue beside the review`() {
        showing({ Workspaces.picked }) { onTable() }

        compose.onNodeWithTag(ReviewWorkspaceTags.STACKED).assertIsDisplayed()
        assertTrue(bounds(ReviewQueueTags.LIST).right <= bounds(ReviewWorkspaceTags.WORKSPACE).left)
        assertEquals(841f, bounds(ReviewWorkspaceTags.WORKSPACE).bottom.value, 1f)
    }

    private fun bounds(tag: String) = compose.onNodeWithTag(tag).getUnclippedBoundsInRoot()

    private fun show(state: ReviewWorkspaceUiState) = showing({ state })

    private fun showing(
        state: () -> ReviewWorkspaceUiState,
        adaptiveInfo: @Composable () -> WindowAdaptiveInfo = { currentWindowAdaptiveInfoV2() }
    ) {
        compose.setContent {
            StrideTheme(darkTheme = false) {
                ReviewWorkspaceScreen(
                    state(),
                    Workspaces.queue,
                    actions,
                    adaptiveInfo = adaptiveInfo(),
                    timeZone = TimeZone.getTimeZone("UTC")
                )
            }
        }
        compose.waitForIdle()
        // The pager says which page it opened on.
        sent.clear()
    }

    /** A vertical fold in the middle of the window, half open. */
    @Composable
    private fun halfOpen(): WindowAdaptiveInfo = with(LocalDensity.current) {
        val hinge = HingeInfo(
            bounds = Rect(HINGE_LEFT.dp.toPx(), 0f, HINGE_RIGHT.dp.toPx(), 1700.dp.toPx()),
            isFlat = false,
            isVertical = true,
            isSeparating = true,
            isOccluding = false
        )
        WindowAdaptiveInfo(currentWindowAdaptiveInfoV2().windowSizeClass, Posture(hingeList = listOf(hinge)))
    }

    /** The Pixel Fold's inner display upright, beside its rail, with the fold across it. */
    @Composable
    private fun onTable(): WindowAdaptiveInfo = with(LocalDensity.current) {
        val hinge = HingeInfo(
            bounds = Rect(0f, 420.dp.toPx(), 613.dp.toPx(), 420.dp.toPx()),
            isFlat = false,
            isVertical = false,
            isSeparating = true,
            isOccluding = false
        )
        val posture = Posture(isTabletop = true, hingeList = listOf(hinge))
        WindowAdaptiveInfo(currentWindowAdaptiveInfoV2().windowSizeClass, posture)
    }

    private val actions = ReviewWorkspaceActions(
        onPick = { taskId -> sent += taskId },
        onRefresh = {},
        onOpenFile = { row -> sent += row.file.path },
        onReload = {},
        onDecide = { decision -> sent += decision },
        onDismissProblem = {},
        onDismissPlan = {},
        onNext = { sent += "toast" },
        onSeePlans = {},
        onOpenOnWeb = { sent += "web" },
        files = DiffActions(
            onNext = { sent += "next" },
            onPrevious = { sent += "previous" },
            onShowPage = { page -> sent += page }
        )
    )

    private companion object {
        /** The 11 inch tablet held upright, less its rail. */
        const val UPRIGHT = "w712dp-h2600dp-xhdpi"
        const val UPRIGHT_SHORT = "w712dp-h700dp-xhdpi"
        const val HINGE_LEFT = 586
        const val HINGE_RIGHT = 606
        const val NOTE = "Approve still asks for a fingerprint or face check"
    }
}
