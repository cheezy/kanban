package com.stridelikeaboss.feature.agents

import android.content.Context
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher.Companion.keyIsDefined
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeDown
import androidx.compose.ui.unit.dp
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.data.BoardColumn
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.testing.reloadWithTalkBack
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** What the Goal screen reads as in its states, and what its rows and button send. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h2000dp-xxhdpi")
class GoalScreenTest {
    @get:Rule
    val compose = createComposeRule()

    private val context: Context = ApplicationProvider.getApplicationContext()
    private val opened = mutableListOf<GoalEffect>()
    private var refreshes = 0
    private var goalsShown = 0

    @Before
    fun checks() {
        compose.enableAccessibilityChecks()
    }

    @Test
    fun `the header names the goal, its board, its agents and its target`() {
        show(SEATS)

        compose.onNode(isHeading() and hasText("Organization seats")).assertIsDisplayed()
        compose.onNodeWithText("G512 · Sales").assertIsDisplayed()
        compose.onNodeWithText("Claude, Codex, and Cursor").assertIsDisplayed()
        compose.onNodeWithText("Part of Q4 Organizations launch").assertIsDisplayed()
    }

    @Test
    fun `the progress is read once, by its bar`() {
        show(SEATS)

        compose.onAllNodes(keyIsDefined(SemanticsProperties.ProgressBarRangeInfo)).assertCountEquals(1)
        compose.onAllNodes(hasText("4/9")).assertCountEquals(0)
        val bar = compose.onNode(keyIsDefined(SemanticsProperties.ProgressBarRangeInfo))
            .fetchSemanticsNode()
            .config[SemanticsProperties.StateDescription]
        assertEquals("4 of 9 done, 1 in review, 2 in progress", bar)
    }

    @Test
    fun `a goal in no target shows no target line`() {
        show(GoalDetails.state(GoalDetails.seats.copy(target = null)))

        compose.onAllNodes(hasText("Part of", substring = true)).assertCountEquals(0)
    }

    @Test
    fun `the columns are headings with their counts, in the board's order`() {
        show(SEATS)

        val headings = compose.onAllNodes(isHeading()).fetchSemanticsNodes()
            .map { node -> node.config[SemanticsProperties.Text].joinToString { text -> text.text } }
        assertEquals(
            listOf("Organization seats", "BACKLOG, 1", "READY, 1", "DOING, 2", "REVIEW, 1", "DONE, 2"),
            headings
        )
    }

    @Test
    fun `a task reads its identifier, title and agent once and its time in words`() {
        show(SEATS)

        val row = compose.onAllNodesWithTag(GoalTags.TASK)[2].fetchSemanticsNode().config
        assertEquals(
            listOf("W2611", "Charge for a seat added mid-cycle", "Claude"),
            row[SemanticsProperties.Text].map { text -> text.text }
        )
        assertEquals(listOf("In Doing for 9 minutes"), row[SemanticsProperties.ContentDescription])
    }

    @Test
    fun `a task with no agent reads none`() {
        show(SEATS)

        val row = compose.onAllNodesWithTag(GoalTags.TASK)[0].fetchSemanticsNode().config
        assertEquals(
            listOf("W2615", "Refund a seat removed mid-cycle"),
            row[SemanticsProperties.Text].map { text -> text.text }
        )
    }

    @Test
    fun `tapping a task sends its own row`() {
        show(SEATS)
        compose.onAllNodesWithTag(GoalTags.TASK)[2].assertHeightIsAtLeast(56.dp).performClick()
        compose.onAllNodesWithTag(GoalTags.TASK)[4].assertHeightIsAtLeast(56.dp).performClick()

        assertEquals(listOf(GoalEffect.OpenTask(2611, 7), GoalEffect.OpenReview(2608)), opened)
    }

    @Test
    fun `the archived line stands under Done and opens nothing`() {
        show(SEATS)

        compose.onNodeWithText("2 archived").assertIsDisplayed()
        compose.onNode(hasClickAction() and hasText("2 archived")).assertDoesNotExist()
    }

    @Test
    fun `an empty column says so where its tasks would be`() {
        show(GoalDetails.state(GoalDetails.seats.copy(tasks = GoalDetails.seats.tasks - BoardColumn.READY)))

        compose.onNodeWithText("Nothing in Ready.").assertIsDisplayed()
        compose.onAllNodes(hasText("Nothing in", substring = true)).assertCountEquals(1)
        compose.onAllNodesWithTag(GoalTags.TASK).assertCountEquals(6)
    }

    @Test
    fun `a goal with no tasks shows its header over five empty columns`() {
        show(GoalDetails.state(GoalDetails.empty))

        compose.onNode(isHeading() and hasText("Organization seats")).assertIsDisplayed()
        compose.onAllNodes(hasText("Nothing in", substring = true)).assertCountEquals(5)
        compose.onAllNodesWithTag(GoalTags.TASK).assertCountEquals(0)
    }

    @Test
    fun `a goal whose tasks are all archived says both under Done`() {
        show(GoalDetails.state(GoalDetails.archivedTasks))

        compose.onNodeWithText("Nothing in Done.").assertIsDisplayed()
        compose.onNodeWithText("2 archived").assertIsDisplayed()
    }

    @Test
    fun `gone shows its sentence alone, with Show Goals`() {
        show(GoalUiState(goalId = 512, gone = true))

        compose.onNodeWithText(string(DesignR.string.goal_gone)).assertIsDisplayed()
        compose.onNodeWithText("Organization seats").assertDoesNotExist()
        compose.onNode(hasClickAction() and hasText(string(DesignR.string.target_show_goals)))
            .assertHeightIsAtLeast(48.dp)
            .performClick()
        assertEquals(1, goalsShown)
    }

    @Test
    fun `loading is read as one label`() {
        show(GoalUiState(goalId = 512))

        compose.onNodeWithContentDescription(string(DesignR.string.goal_loading)).assertIsDisplayed()
    }

    @Test
    fun `offline with nothing saved says so`() {
        show(GoalUiState(goalId = 512, lastLoadFailed = true))

        compose.onNodeWithTag(GoalTags.NOTHING_SAVED).assertIsDisplayed()
    }

    @Test
    fun `offline the saved copy shows under the banner with its fetch time`() {
        show(SEATS.copy(online = false))

        compose.onNodeWithText(string(DesignR.string.offline_banner, "2:00 PM")).assertIsDisplayed()
        compose.onNodeWithText("Organization seats").assertIsDisplayed()
    }

    @Test
    fun `online shows no banner`() {
        show(SEATS)

        compose.onNodeWithText(string(DesignR.string.offline_banner, "2:00 PM")).assertDoesNotExist()
    }

    @Test
    fun `a pull refreshes`() {
        show(SEATS)
        compose.onNodeWithTag(GoalTags.LIST).performTouchInput { swipeDown() }
        compose.waitForIdle()

        assertEquals(1, refreshes)
    }

    @Test
    fun `a pull on the gone screen refreshes too`() {
        show(GoalUiState(goalId = 512, gone = true))
        compose.onNodeWithTag(GoalTags.LIST).performTouchInput { swipeDown() }
        compose.waitForIdle()

        assertEquals(1, refreshes)
    }

    @Test
    fun `TalkBack's Reload refreshes with no pull`() {
        show(SEATS)
        compose.reloadWithTalkBack("Reload")

        assertEquals(1, refreshes)
    }

    private fun show(state: GoalUiState) {
        compose.setContent {
            StrideTheme(darkTheme = false) {
                GoalScreen(
                    state = state,
                    actions = GoalActions(
                        onOpenRow = { row -> opened += row.opens },
                        onShowGoals = { goalsShown += 1 },
                        onRefresh = { refreshes += 1 }
                    ),
                    timeZone = TimeZone.getTimeZone("UTC")
                )
            }
        }
    }

    private fun string(id: Int, vararg args: Any): String = context.getString(id, *args)

    private companion object {
        val SEATS = GoalDetails.state(GoalDetails.seats)
    }
}
