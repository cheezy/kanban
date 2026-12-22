package com.stridelikeaboss.feature.agents

import android.content.Context
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertAll
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsSelected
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
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.unit.dp
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.data.AgentRoster
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.GoalContent
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h2000dp-xxhdpi")
class AgentsScreenTest {
    @get:Rule
    val compose = createComposeRule()

    private val context: Context = ApplicationProvider.getApplicationContext()
    private val sides = mutableListOf<AgentsSide>()
    private val opened = mutableListOf<GoalContent>()

    @Before
    fun checks() {
        compose.enableAccessibilityChecks()
    }

    @Test
    fun `a row reads its name, task, last activity and pill, and nothing else`() {
        show(Agents.state())

        assertEquals(
            listOf(
                "Claude Opus 4.6",
                "W2711 · Export board to CSV",
                string(DesignR.string.agent_last_active, "4 minutes ago"),
                string(DesignR.string.agent_chip_doing)
            ),
            rowTexts(0)
        )
    }

    @Test
    fun `each pill says its state in words`() {
        show(Agents.state())

        assertEquals(
            listOf(
                string(DesignR.string.agent_chip_doing),
                string(DesignR.string.agent_chip_review),
                string(DesignR.string.agent_stuck),
                string(DesignR.string.agent_dormant)
            ),
            List(Agents.roster.agents.size) { index -> rowTexts(index).last() }
        )
    }

    @Test
    fun `a waiting agent reads Waiting for review`() {
        show(Agents.state())

        assertEquals(string(DesignR.string.agent_waiting_review), rowTexts(1)[1])
    }

    @Test
    fun `an idle agent reads no task`() {
        show(Agents.state())

        assertEquals(
            listOf(
                "Aider",
                string(DesignR.string.agent_last_active, "last week"),
                string(DesignR.string.agent_dormant)
            ),
            rowTexts(3)
        )
    }

    @Test
    fun `no row opens anything`() {
        show(Agents.state())

        compose.onAllNodesWithTag(AgentsTags.ROW).assertCountEquals(4)
        compose.onAllNodesWithTag(AgentsTags.ROW).assertAll(hasClickAction().not())
    }

    @Test
    fun `the section headings are headings with their counts`() {
        show(Agents.state())

        compose.onNode(isHeading() and hasText("3 of 4 busy", substring = true)).assertIsDisplayed()
        compose.onNode(isHeading() and hasText("2 open", substring = true)).assertIsDisplayed()
    }

    @Test
    fun `tapping a goal sends its card`() {
        val state = Agents.state()
        show(state)
        compose.onNodeWithText("Webhook reliability").performClick()

        assertSame(state.goals[1].content, opened.single())
    }

    @Test
    fun `a goal with a failed hook says Hook failed`() {
        show(Agents.state())

        compose.onNodeWithText(string(DesignR.string.goal_hook_failed), useUnmergedTree = true).assertIsDisplayed()
    }

    @Test
    fun `the switch's chips are tabs and say which is chosen`() {
        show(Agents.state())

        chip(DesignR.string.agents_side_agents).assertIsSelected()
        chip(DesignR.string.agents_side_targets).assertIsNotSelected()
        chip(DesignR.string.agents_side_goals)
            .assertIsNotSelected()
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab))
    }

    @Test
    fun `a chip selects its side`() {
        show(Agents.state())

        chip(DesignR.string.agents_side_targets).performClick()
        chip(DesignR.string.agents_side_goals).performClick()

        assertEquals(listOf(AgentsSide.TARGETS, AgentsSide.GOALS), sides)
    }

    @Test
    fun `Targets shows its list and no roster`() {
        show(Agents.state(side = AgentsSide.TARGETS))

        compose.onNodeWithTag(AgentsTags.TARGETS_LOADING).assertIsDisplayed()
        compose.onAllNodesWithTag(AgentsTags.ROW).assertCountEquals(0)
        compose.onAllNodesWithTag(AgentsTags.GOALS_FILTERS).assertCountEquals(0)
    }

    @Test
    fun `Goals shows its filters and no roster`() {
        show(Agents.state(side = AgentsSide.GOALS))

        compose.onNodeWithTag(AgentsTags.GOALS_FILTERS).assertIsDisplayed()
        compose.onAllNodesWithTag(AgentsTags.ROW).assertCountEquals(0)
        compose.onAllNodesWithTag(AgentsTags.GOALS).assertCountEquals(0)
    }

    @Test
    fun `no agents shows the empty line`() {
        show(Agents.state(roster = AgentRoster(emptyList(), emptyList())))

        compose.onNodeWithText(string(DesignR.string.agents_empty)).assertIsDisplayed()
        compose.onAllNodes(isHeading()).assertCountEquals(0)
    }

    @Test
    fun `loading shows the skeleton read as one label`() {
        show(AgentsUiState())

        compose.onNodeWithContentDescription(string(DesignR.string.agents_loading)).assertIsDisplayed()
    }

    @Test
    fun `offline with nothing saved says so`() {
        show(AgentsUiState(online = false))

        compose.onNodeWithTag(AgentsTags.NOTHING_SAVED).assertIsDisplayed()
    }

    @Test
    @Config(qualifiers = "w1280dp-h900dp-xhdpi")
    fun `on a tablet the roster keeps to the board's 640 dp column`() {
        show(Agents.state())

        compose.onNodeWithTag(AgentsTags.LIST).assertWidthIsEqualTo(640.dp)
    }

    @Test
    fun `the Live marker reads Live once`() {
        compose.setContent { StrideTheme(darkTheme = false) { LiveMarker() } }

        compose.onNodeWithTag(AgentsTags.LIVE)
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.Text, listOf(liveText())))
    }

    private fun liveText() = AnnotatedString(string(DesignR.string.agents_live))

    private fun show(state: AgentsUiState) {
        compose.setContent {
            StrideTheme(darkTheme = false) {
                AgentsScreen(
                    state = state,
                    targets = TargetsUiState(),
                    goals = GoalsUiState(),
                    actions = AgentsActions(onSelect = { side ->
                        sides += side
                    }, onOpenGoal = { goal -> opened += goal }),
                    timeZone = TimeZone.getTimeZone("UTC")
                )
            }
        }
    }

    private fun chip(label: Int) = compose.onNode(hasText(string(label)) and hasClickAction())

    private fun rowTexts(index: Int): List<String> = compose.onAllNodesWithTag(AgentsTags.ROW)[index]
        .fetchSemanticsNode()
        .config[SemanticsProperties.Text]
        .map { text -> text.text }

    private fun string(id: Int, vararg args: Any): String = context.getString(id, *args)
}
