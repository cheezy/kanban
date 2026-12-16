package com.stridelikeaboss.feature.review

import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertHasClickAction
import androidx.compose.ui.test.assertHasNoClickAction
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.filterToOne
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onChildren
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.data.ReviewConflict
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

/** The review's order, its buttons while a notice shows, and which files open. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h2400dp-xxhdpi")
class ReviewScreenTest {
    @get:Rule
    val compose = createComposeRule()

    private val opened = mutableListOf<String>()
    private val decided = mutableListOf<ReviewDecision>()
    private var reloads = 0
    private val calls = mutableListOf<String>()

    @Before
    fun checks() {
        compose.enableAccessibilityChecks()
    }

    @Test
    fun `the sections follow the design's order, verdicts before the files`() {
        show(REVIEW)

        val tags =
            listOf(ReviewTags.TITLE, ReviewTags.SUMMARY, ReviewTags.VERDICTS, ReviewTags.CHECKS, ReviewTags.FILES)
        val tops = tags.map { tag -> compose.onNodeWithTag(tag).fetchSemanticsNode().boundsInRoot.top }
        assertEquals(tops.sorted(), tops)
    }

    @Test
    fun `the flagged file is listed first and opens`() {
        show(REVIEW)

        val rows = compose.onAllNodesWithTag(ReviewTags.FILE_ROW)
        rows.assertCountEquals(6)
        val first = rows.fetchSemanticsNodes().first()
        val flagged = compose.onNode(hasContentDescription("admin.html.heex", substring = true))
        assertEquals(first.id, flagged.fetchSemanticsNode().id)
        flagged.assertHasClickAction().performClick()
        assertEquals(listOf("lib/kanban_web/live/org_live/admin.html.heex"), opened)
    }

    @Test
    fun `a file row is at least 46 dp high and 48 dp from the next one so their touch areas do not overlap`() {
        show(REVIEW)

        val rows = compose.onAllNodesWithTag(ReviewTags.FILE_ROW).fetchSemanticsNodes()
        val heights = rows.map { node -> with(compose.density) { node.size.height.toDp() } }
        assertEquals(emptyList<Dp>(), heights.filter { height -> height < 46.dp })
        val pitches = rows.zipWithNext().map { (upper, lower) ->
            with(compose.density) { (lower.boundsInRoot.top - upper.boundsInRoot.top).toDp() }
        }
        assertTrue(pitches.isNotEmpty())
        assertEquals(emptyList<Dp>(), pitches.filter { pitch -> pitch < 48.dp })
        val touch = rows.map { node -> node.touchBoundsInRoot }
        val overlaps = touch.zipWithNext().filter { (upper, lower) -> upper.bottom > lower.top }
        assertEquals(emptyList<Pair<Rect, Rect>>(), overlaps)
    }

    @Test
    fun `a file with no index shows no counts and does not open`() {
        show(REVIEW)

        val image = compose.onNode(hasContentDescription("seats.png", substring = true))
        image.assertHasNoClickAction()
        compose.onNodeWithText("+6", useUnmergedTree = true).assertIsDisplayed()
        assertEquals(5, countsShown())
    }

    @Test
    fun `a review with no files draws no files section`() {
        show(REVIEW.copy(review = ReviewContent(Reviews.seatCount.copy(files = emptyList()))))

        compose.onNodeWithTag(ReviewTags.CHECKS).assertIsDisplayed()
        compose.onAllNodesWithTag(ReviewTags.FILES).assertCountEquals(0)
        compose.onAllNodesWithTag(ReviewTags.FILE_ROW).assertCountEquals(0)
    }

    @Test
    fun `when no file has a stored diff every row is listed and none opens or shows counts`() {
        show(REVIEW.copy(review = ReviewContent(Reviews.noDiffs)))

        val rows = compose.onAllNodesWithTag(ReviewTags.FILE_ROW)
        rows.assertCountEquals(6)
        val clickable = rows.fetchSemanticsNodes().filter { node -> SemanticsActions.OnClick in node.config }
        assertEquals(0, clickable.size)
        assertEquals(0, countsShown())
    }

    @Test
    fun `both buttons decide while no notice shows`() {
        show(REVIEW)

        approve().assertIsEnabled().performClick()
        requestChanges().assertIsEnabled().performClick()
        assertEquals(listOf(ReviewDecision.APPROVE, ReviewDecision.REQUEST_CHANGES), decided)
    }

    @Test
    fun `a resubmitted review shows its notice with Reload and disables both buttons`() {
        show(REVIEW.copy(notice = ReviewNotice(ReviewConflict.Resubmitted)))

        compose.onNodeWithTag(ReviewTags.NOTICE).assertIsDisplayed()
        compose.onNodeWithText("Resubmitted").assertIsDisplayed()
        approve().assertIsNotEnabled()
        requestChanges().assertIsNotEnabled()
        compose.onNodeWithTag(ReviewTags.RELOAD).performClick()
        assertEquals(1, reloads)
    }

    @Test
    fun `an unavailable review says so, with no buttons`() {
        show(ReviewUiState(taskId = Reviews.TASK_ID, unavailable = true, now = NOW))

        compose.onNodeWithTag(ReviewTags.UNAVAILABLE).assertIsDisplayed()
        compose.onAllNodesWithTag(ReviewTags.APPROVE).assertCountEquals(0)
    }

    @Test
    @Config(qualifiers = "w1280dp-h1600dp-xhdpi")
    fun `on a tablet the list keeps to the review's width, centred`() {
        show(REVIEW)

        val list = compose.onNodeWithTag(ReviewTags.LIST).getUnclippedBoundsInRoot()
        assertEquals(MAX_WIDTH, list.right - list.left)
        assertEquals((1280.dp - MAX_WIDTH) / 2, list.left)
    }

    @Test
    fun `offline both buttons wait and say they need a connection`() {
        show(REVIEW.copy(online = false))

        compose.onNodeWithTag(ReviewTags.NEEDS_CONNECTION).assertIsDisplayed()
        val waits = SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, NEEDS_CONNECTION)
        compose.onNodeWithTag(ReviewTags.REQUEST_CHANGES).assertIsNotEnabled().assert(waits)
        compose.onNodeWithTag(ReviewTags.APPROVE).assertIsNotEnabled().assert(waits)
        assertEquals(0, compose.onAllNodes(hasText(NEEDS_CONNECTION)).fetchSemanticsNodes().size)
    }

    @Test
    fun `online no button says it needs a connection`() {
        show(REVIEW)

        compose.onAllNodesWithTag(ReviewTags.NEEDS_CONNECTION).assertCountEquals(0)
        compose.onNodeWithTag(ReviewTags.APPROVE)
            .assert(SemanticsMatcher.keyNotDefined(SemanticsProperties.StateDescription))
    }

    @Test
    fun `the bar is pinned below the list at the normal size`() {
        show(REVIEW)

        compose.onNodeWithTag(ReviewTags.ACTION_BAR).assertIsDisplayed()
        compose.onAllNodesWithTag(ReviewTags.INLINE_ACTIONS).assertCountEquals(0)
    }

    @Test
    @Config(qualifiers = "de-w411dp-h2400dp-xxhdpi")
    fun `in German at the normal size both bar labels keep to one line`() {
        show(REVIEW)

        val lines = listOf(ReviewTags.REQUEST_CHANGES, ReviewTags.APPROVE).map { tag -> labelLines(tag) }
        assertEquals(listOf(1, 1), lines)
    }

    @Test
    @Config(qualifiers = "de-w411dp-h2400dp-xxhdpi")
    fun `at the largest text the buttons scroll with the files`() {
        RuntimeEnvironment.setFontScale(2f)
        show(REVIEW)

        compose.onAllNodesWithTag(ReviewTags.ACTION_BAR).assertCountEquals(0)
        compose.onNodeWithTag(ReviewTags.LIST).performScrollToNode(hasTestTag(ReviewTags.INLINE_ACTIONS))
        val files = compose.onNodeWithTag(ReviewTags.FILES).fetchSemanticsNode().boundsInRoot
        val actions = compose.onNodeWithTag(ReviewTags.INLINE_ACTIONS).fetchSemanticsNode().boundsInRoot
        assert(actions.top >= files.bottom) {
            "the buttons start at ${actions.top}, above the files' end ${files.bottom}"
        }
        approve().assertIsEnabled()
    }

    @Test
    fun `an approval on its way disables both buttons`() {
        show(REVIEW.copy(approving = true))

        approve().assertIsNotEnabled()
        requestChanges().assertIsNotEnabled()
    }

    @Test
    fun `Approved names what can start, hides the buttons and Next goes on`() {
        show(REVIEW.copy(approved = ApprovedNotice(listOf("W2702", "W2703"))))

        compose.onNodeWithText("Approved. W2702 and W2703 can start.").assertIsDisplayed()
        compose.onAllNodesWithTag(ReviewTags.APPROVE).assertCountEquals(0)
        compose.onNodeWithTag(ReviewTags.NEXT).assertIsDisplayed().performClick()
        assertEquals(listOf("next"), calls)
    }

    @Test
    fun `Changes requested names who picks them up, hides the buttons and Next goes on`() {
        show(REVIEW.copy(changesRequested = ChangesRequestedNotice("W2701", "Claude")))

        compose.onNodeWithText("Changes requested. W2701 is waiting for Claude to pick up the changes.")
            .assertIsDisplayed()
        compose.onAllNodesWithTag(ReviewTags.APPROVE).assertCountEquals(0)
        compose.onAllNodesWithTag(ReviewTags.REQUEST_CHANGES).assertCountEquals(0)
        compose.onNodeWithTag(ReviewTags.NEXT).assertIsDisplayed().performClick()
        assertEquals(listOf("next"), calls)
    }

    @Test
    fun `Changes requested with no agent says the agent`() {
        show(REVIEW.copy(changesRequested = ChangesRequestedNotice("W2701", null)))

        compose.onNodeWithText("Changes requested. W2701 is waiting for the agent to pick up the changes.")
            .assertIsDisplayed()
    }

    @Test
    fun `the plan notice offers the plans and closes`() {
        show(REVIEW.copy(planRequired = true))

        compose.onNodeWithTag(ReviewTags.PLAN).assertIsDisplayed()
        compose.onNodeWithTag(ReviewTags.SEE_PLANS).performClick()
        compose.onNodeWithContentDescription("Close").performClick()
        assertEquals(listOf("seePlans", "dismissPlan"), calls)
    }

    @Test
    fun `a change too large for a phone shows the guard and swaps Approve for the web button`() {
        show(REVIEW.copy(review = ReviewContent(Reviews.large)))

        compose.onNodeWithTag(ReviewTags.LARGE).assertIsDisplayed()
        compose.onNodeWithText("31 files and 2140 changed lines", substring = true).assertIsDisplayed()
        compose.onAllNodesWithTag(ReviewTags.APPROVE).assertCountEquals(0)
        requestChanges().assertIsEnabled()
        compose.onNodeWithTag(ReviewTags.OPEN_ON_WEB).assertIsEnabled().performClick()
        assertEquals(listOf("openOnWeb"), calls)
    }

    @Test
    fun `the web button tells TalkBack it opens the review on the web`() {
        show(REVIEW.copy(review = ReviewContent(Reviews.large)))

        val action = compose.onNodeWithTag(ReviewTags.OPEN_ON_WEB).fetchSemanticsNode()
            .config[SemanticsActions.OnClick]
        assertEquals("Opens this review on the web", action.label)
        compose.onNodeWithText("Approve on tablet or web").assertIsDisplayed()
    }

    @Test
    fun `under a conflict notice the web button is off`() {
        show(REVIEW.copy(review = ReviewContent(Reviews.large), notice = ReviewNotice(ReviewConflict.Resubmitted)))

        compose.onNodeWithTag(ReviewTags.OPEN_ON_WEB).assertIsNotEnabled().performClick()
        assertTrue(calls.isEmpty())
    }

    @Test
    fun `with the files uncounted the guard shows the changed lines alone`() {
        show(REVIEW.copy(review = ReviewContent(Reviews.largeFilesUnknown)))

        compose.onNodeWithText("2140 changed lines", substring = true).assertIsDisplayed()
        assertEquals(0, compose.onAllNodes(hasText("files and", substring = true)).fetchSemanticsNodes().size)
    }

    @Test
    @Config(qualifiers = "de-w411dp-h2400dp-xxhdpi")
    fun `at the largest text the web button stands after the files in Approve's place`() {
        RuntimeEnvironment.setFontScale(2f)
        show(REVIEW.copy(review = ReviewContent(Reviews.large)))

        compose.onNodeWithTag(ReviewTags.LIST).performScrollToNode(hasTestTag(ReviewTags.INLINE_ACTIONS))
        compose.onAllNodesWithTag(ReviewTags.APPROVE).assertCountEquals(0)
        compose.onNode(hasTestTag(ReviewTags.OPEN_ON_WEB) and hasAnyAncestor(hasTestTag(ReviewTags.INLINE_ACTIONS)))
            .assertIsEnabled()
            .performClick()
        assertEquals(listOf("openOnWeb"), calls)
    }

    @Test
    fun `a problem shows its message over the review and closes`() {
        show(REVIEW.copy(problem = ApproveProblem.EXPIRED))

        compose.onNodeWithTag(ReviewTags.PROBLEM).assertIsDisplayed()
        compose.onNodeWithTag(ReviewTags.PROBLEM).onChildren().filterToOne(hasClickAction()).performClick()
        approve().assertIsEnabled()
        assertEquals(listOf("dismissProblem"), calls)
    }

    private fun approve(): SemanticsNodeInteraction = compose.onNodeWithTag(ReviewTags.APPROVE)

    private fun requestChanges(): SemanticsNodeInteraction = compose.onNodeWithTag(ReviewTags.REQUEST_CHANGES)

    /** How many lines the button's label text laid out on. */
    private fun labelLines(tag: String): Int {
        val label = compose.onNode(hasAnyAncestor(hasTestTag(tag)) and hasText("", substring = true), true)
        val layouts = mutableListOf<TextLayoutResult>()
        label.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { read -> read(layouts) }
        return layouts.single().lineCount
    }

    /** The added counts drawn, one for each file that opens. */
    private fun countsShown(): Int =
        compose.onAllNodes(hasText("+", substring = true), useUnmergedTree = true).fetchSemanticsNodes().size

    private fun show(state: ReviewUiState) {
        compose.setContent {
            StrideTheme(darkTheme = false) {
                ReviewScreen(
                    state = state,
                    onOpenFile = { row -> opened += row.file.path },
                    onReload = { reloads += 1 },
                    onDecide = { decision -> decided += decision },
                    onDismissProblem = { calls += "dismissProblem" },
                    onDismissPlan = { calls += "dismissPlan" },
                    onNext = { calls += "next" },
                    onSeePlans = { calls += "seePlans" },
                    onOpenOnWeb = { calls += "openOnWeb" },
                    timeZone = TimeZone.getTimeZone("UTC")
                )
            }
        }
    }

    private companion object {
        val REVIEW = ReviewUiState(
            taskId = Reviews.TASK_ID,
            review = ReviewContent(Reviews.seatCount),
            fetchedAt = NOW,
            now = NOW
        )
        const val NEEDS_CONNECTION = "Needs a connection"
    }
}
