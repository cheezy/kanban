package com.stridelikeaboss.feature.agents

import android.content.Context
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher.Companion.keyIsDefined
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertHeightIsEqualTo
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertWidthIsEqualTo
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
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.testing.reloadWithTalkBack
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** What the Target screen reads as in its states, and what its rows and buttons send. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h2000dp-xxhdpi")
class TargetScreenTest {
    @get:Rule
    val compose = createComposeRule()

    private val context: Context = ApplicationProvider.getApplicationContext()
    private val opened = mutableListOf<Int>()
    private var refreshes = 0
    private var goalsShown = 0

    @Before
    fun checks() {
        compose.enableAccessibilityChecks()
    }

    @Test
    fun `the header names the target with its status and dates`() {
        show(AT_RISK)

        compose.onNode(isHeading() and hasText("Q4 Organizations launch")).assertIsDisplayed()
        compose.onNodeWithText(string(DesignR.string.target_status_at_risk)).assertIsDisplayed()
        compose.onNodeWithText("Due Dec 15, 2026 · est. Dec 22, 2026").assertIsDisplayed()
    }

    @Test
    fun `the risk box says why, in the server's reasons`() {
        show(AT_RISK)

        compose.onNode(isHeading() and hasText(string(DesignR.string.target_risk_heading))).assertIsDisplayed()
        compose.onNodeWithText(string(DesignR.string.target_risk_slip, "Dec 22, 2026", "Dec 15, 2026"))
            .assertIsDisplayed()
        assertEquals(
            listOf("G512 · Organization seats", "Claude", string(DesignR.string.agent_stuck)),
            texts(TargetTags.STALLED, 0)
        )
    }

    @Test
    fun `a target with no reason shows no risk box`() {
        show(TargetDetails.state(TargetDetails.atRisk.copy(risk = null)))

        compose.onAllNodesWithTag(TargetTags.RISK).assertCountEquals(0)
    }

    @Test
    fun `the progress reads a value with its label and no bar`() {
        show(AT_RISK)

        assertEquals(
            listOf(string(DesignR.string.target_work_done), "63% · 15 of 24 tasks"),
            texts(TargetTags.VALUE, 0)
        )
        assertEquals(
            listOf(string(DesignR.string.target_estimated_finish), "Dec 22, 2026"),
            texts(TargetTags.VALUE, 1)
        )
        // The four goals' bars are read with their rows, and the progress card's is not.
        compose.onAllNodes(keyIsDefined(SemanticsProperties.ProgressBarRangeInfo)).assertCountEquals(4)
    }

    @Test
    fun `a target with no estimate shows no finish`() {
        show(TargetDetails.state(TargetDetails.archived))

        compose.onAllNodesWithTag(TargetTags.VALUE).assertCountEquals(1)
    }

    @Test
    fun `a goal reads its title, what waits and its board once`() {
        show(AT_RISK)

        assertEquals(listOf("G512", "Organization seats", "Sales"), texts(TargetTags.GOAL, 0))
        val row = compose.onAllNodesWithTag(TargetTags.GOAL)[0].fetchSemanticsNode().config
        assertTrue(row[SemanticsProperties.StateDescription].startsWith("4 of 9 done"))
        assertEquals(listOf("1 waiting on you"), row[SemanticsProperties.ContentDescription])
    }

    @Test
    fun `a goal nothing waits on reads no note`() {
        val goals = listOf(TargetDetails.seats.copy(waitingOnYou = 0))
        show(TargetDetails.state(TargetDetails.atRisk.copy(goals = goals)))

        val row = compose.onNodeWithTag(TargetTags.GOAL).fetchSemanticsNode().config
        assertFalse(SemanticsProperties.ContentDescription in row)
        assertEquals(listOf("G512", "Organization seats", "Sales"), texts(TargetTags.GOAL, 0))
    }

    @Test
    fun `a goal with a failed hook and one done say so in words`() {
        show(AT_RISK)

        assertEquals(string(DesignR.string.goal_hook_failed), texts(TargetTags.GOAL, 2)[2])
        assertEquals(string(DesignR.string.goal_done), texts(TargetTags.GOAL, 3)[2])
    }

    @Test
    fun `tapping a goal opens it`() {
        show(AT_RISK)
        compose.onAllNodesWithTag(TargetTags.GOAL)[1].assertHeightIsAtLeast(48.dp).performClick()

        assertEquals(listOf(514), opened)
    }

    @Test
    fun `the goals heading counts the goals done`() {
        show(AT_RISK)

        compose.onNode(isHeading() and hasText("2 of 4 done")).assertIsDisplayed()
    }

    @Test
    fun `no goal shows the empty line and no count`() {
        show(TargetDetails.state(TargetDetails.empty))

        compose.onNodeWithText(string(DesignR.string.target_no_goals)).assertIsDisplayed()
        compose.onAllNodesWithTag(TargetTags.GOAL).assertCountEquals(0)
        compose.onNode(isHeading() and hasText("done", substring = true)).assertDoesNotExist()
    }

    @Test
    fun `an archived target says so in words`() {
        show(TargetDetails.state(TargetDetails.archived))

        compose.onNodeWithText(string(DesignR.string.targets_archived)).assertIsDisplayed()
    }

    @Test
    fun `not found shows its sentence alone, with Show Goals`() {
        show(TargetUiState(targetId = 31, gone = true))

        compose.onNodeWithText(string(DesignR.string.target_not_found)).assertIsDisplayed()
        compose.onNodeWithText("Q4 Organizations launch").assertDoesNotExist()
        compose.onNode(hasClickAction() and hasText(string(DesignR.string.target_show_goals)))
            .assertHeightIsAtLeast(48.dp)
            .performClick()
        assertEquals(1, goalsShown)
    }

    @Test
    fun `loading is read as one label`() {
        show(TargetUiState(targetId = 31))

        compose.onNodeWithContentDescription(string(DesignR.string.target_loading)).assertIsDisplayed()
    }

    @Test
    fun `offline with nothing saved says so`() {
        show(TargetUiState(targetId = 31, lastLoadFailed = true))

        compose.onNodeWithTag(TargetTags.NOTHING_SAVED).assertIsDisplayed()
    }

    @Test
    fun `offline the saved copy shows under the banner with its fetch time`() {
        show(AT_RISK.copy(online = false))

        compose.onNodeWithText(string(DesignR.string.offline_banner, "2:00 PM")).assertIsDisplayed()
        compose.onNodeWithText("Q4 Organizations launch").assertIsDisplayed()
    }

    @Test
    fun `online shows no banner`() {
        show(AT_RISK)

        compose.onNodeWithText(string(DesignR.string.offline_banner, "2:00 PM")).assertDoesNotExist()
    }

    @Test
    fun `a pull refreshes`() {
        show(AT_RISK)
        compose.onNodeWithTag(TargetTags.LIST).performTouchInput { swipeDown() }
        compose.waitForIdle()

        assertEquals(1, refreshes)
    }

    @Test
    fun `a pull on the not-found screen refreshes too`() {
        show(TargetUiState(targetId = 31, gone = true))
        compose.onNodeWithTag(TargetTags.LIST).performTouchInput { swipeDown() }
        compose.waitForIdle()

        assertEquals(1, refreshes)
    }

    @Test
    fun `TalkBack's Reload refreshes with no pull`() {
        show(AT_RISK)
        compose.reloadWithTalkBack("Reload")

        assertEquals(1, refreshes)
    }

    @Test
    fun `the web button is a 48 dp button with a name`() {
        var webs = 0
        compose.setContent { StrideTheme(darkTheme = false) { TargetWebButton(onOpenOnWeb = { webs += 1 }) } }

        compose.onNodeWithContentDescription(string(DesignR.string.now_open_on_web))
            .assertWidthIsEqualTo(48.dp)
            .assertHeightIsEqualTo(48.dp)
            .performClick()
        assertEquals(1, webs)
    }

    private fun show(state: TargetUiState) {
        compose.setContent {
            StrideTheme(darkTheme = false) {
                TargetScreen(
                    state = state,
                    actions = TargetActions(
                        onOpenGoal = { goal -> opened += goal.id },
                        onShowGoals = { goalsShown += 1 },
                        onRefresh = { refreshes += 1 }
                    ),
                    timeZone = TimeZone.getTimeZone("UTC")
                )
            }
        }
    }

    private fun texts(tag: String, index: Int): List<String> = compose.onAllNodesWithTag(tag)[index]
        .fetchSemanticsNode()
        .config[SemanticsProperties.Text]
        .map { text -> text.text }

    private fun string(id: Int, vararg args: Any): String = context.getString(id, *args)

    private companion object {
        val AT_RISK = TargetDetails.state(TargetDetails.atRisk)
    }
}
