package com.stridelikeaboss.feature.agents

import android.content.Context
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertAll
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeDown
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.testing.hasCustomAction
import com.stridelikeaboss.core.designsystem.testing.reloadWithTalkBack
import java.util.Locale
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h2000dp-xxhdpi")
class TargetsScreenTest {
    @get:Rule
    val compose = createComposeRule()

    private val context: Context = ApplicationProvider.getApplicationContext()
    private val opened = mutableListOf<TargetRowContent>()
    private var refreshes = 0

    @Before
    fun checks() {
        compose.enableAccessibilityChecks()
    }

    @Test
    fun `a row reads its name, pill, dates and counts as one`() {
        show(LIST)

        assertEquals(
            listOf(
                "Q1 launch",
                string(DesignR.string.target_status_at_risk),
                string(DesignR.string.targets_due_estimate, "Dec 15, 2026", "Dec 19, 2026"),
                "6 of 20 tasks · 5 goals"
            ),
            rowTexts(AgentsTags.TARGET_OPENS, 0)
        )
    }

    @Test
    fun `a row with no forecast shows its due date alone`() {
        show(LIST)

        assertEquals(
            listOf(
                "Security audit",
                string(DesignR.string.target_status_missed),
                string(DesignR.string.targets_due, "Nov 30, 2026"),
                "3 of 8 tasks · 2 goals"
            ),
            rowTexts(AgentsTags.TARGET, 1)
        )
    }

    @Test
    fun `the progress bar is not read with the row`() {
        show(LIST)

        val row = compose.onAllNodesWithTag(AgentsTags.TARGET_OPENS)[0].fetchSemanticsNode()
        assertFalse(SemanticsProperties.ProgressBarRangeInfo in row.config)
    }

    @Test
    fun `an archived target and an unknown status say so in words`() {
        show(LIST)

        assertEquals(
            listOf(string(DesignR.string.target_status_complete), string(DesignR.string.targets_archived)),
            rowTexts(AgentsTags.TARGET_OPENS, 1).subList(1, 3)
        )
        assertEquals(string(DesignR.string.targets_status_unknown), rowTexts(AgentsTags.TARGET, 2)[1])
    }

    @Test
    fun `only the rows that open are buttons`() {
        show(LIST)

        compose.onAllNodesWithTag(AgentsTags.TARGET_OPENS).assertCountEquals(2).assertAll(hasClickAction())
        compose.onAllNodesWithTag(AgentsTags.TARGET).assertCountEquals(3).assertAll(!hasClickAction())
    }

    @Test
    fun `tapping a row that opens sends that row`() {
        show(LIST)
        compose.onAllNodesWithTag(AgentsTags.TARGET_OPENS)[0].performClick()

        assertEquals(listOf(Targets.launch.id), opened.map(TargetRowContent::id))
    }

    @Test
    fun `the heading is a heading with the at-risk count`() {
        show(LIST)

        compose.onNode(isHeading() and hasText("1 at risk", substring = true)).assertIsDisplayed()
    }

    @Test
    fun `each tile reads its count with its status`() {
        show(LIST)

        compose.onNode(hasText("1") and hasText(string(DesignR.string.target_status_on_track))).assertIsDisplayed()
        compose.onNode(hasText("1") and hasText(string(DesignR.string.target_status_complete))).assertIsDisplayed()
    }

    @Test
    fun `loading shows the skeleton read as one label`() {
        show(TargetsUiState())

        compose.onNodeWithContentDescription(string(DesignR.string.targets_loading)).assertIsDisplayed()
        compose.onAllNodesWithTag(AgentsTags.TARGET_ROWS).assertCountEquals(0)
    }

    @Test
    fun `no target shows the empty line`() {
        show(TargetsUiState(hasAnswer = true))

        compose.onNode(hasText(string(DesignR.string.targets_empty))).assertIsDisplayed()
        compose.onAllNodesWithTag(AgentsTags.TARGET_TILES).assertCountEquals(0)
    }

    @Test
    fun `offline with nothing saved says so`() {
        show(TargetsUiState(online = false))

        compose.onNodeWithTag(AgentsTags.TARGETS_NOTHING_SAVED).assertIsDisplayed()
    }

    @Test
    fun `the Targets chip counts the targets once they answered`() {
        show(LIST)

        compose.onNode(
            hasClickAction() and hasText(string(DesignR.string.agents_side_targets)) and hasText("5")
        ).assertIsDisplayed()
    }

    @Test
    fun `offline the saved list shows under the banner with its fetch time`() {
        show(LIST.copy(online = false))

        compose.onNode(hasText(string(DesignR.string.offline_banner, "2:00 PM"))).assertIsDisplayed()
        compose.onAllNodesWithTag(AgentsTags.TARGET_OPENS).assertCountEquals(2)
    }

    @Test
    fun `a pull on Targets refreshes the targets`() {
        show(LIST)
        compose.onNodeWithTag(AgentsTags.LIST).performTouchInput { swipeDown() }
        compose.waitForIdle()

        assertEquals(1, refreshes)
    }

    @Test
    fun `a pull on Agents refreshes nothing`() {
        show(LIST, side = AgentsSide.AGENTS)
        compose.onNodeWithTag(AgentsTags.LIST).performTouchInput { swipeDown() }
        compose.waitForIdle()

        assertEquals(0, refreshes)
    }

    @Test
    fun `TalkBack's Reload on Targets refreshes the targets with no pull`() {
        show(LIST)
        compose.reloadWithTalkBack("Reload")

        assertEquals(1, refreshes)
    }

    @Test
    fun `Agents, which is live, offers TalkBack no Reload`() {
        show(LIST, side = AgentsSide.AGENTS)

        compose.onAllNodes(hasCustomAction("Reload")).assertCountEquals(0)
    }

    @Test
    @Config(qualifiers = "de-w255dp-h3000dp-xhdpi")
    fun `in the narrowest column the heading's count goes under a heading it would break`() {
        RuntimeEnvironment.setFontScale(2f)
        show(LIST)

        assertUnder(string(DesignR.string.agents_side_targets).uppercase(Locale.GERMAN), "1 gefährdet")
    }

    @Test
    @Config(qualifiers = "de-w255dp-h3000dp-xhdpi")
    fun `in the narrowest column a second pill goes under the first`() {
        RuntimeEnvironment.setFontScale(2f)
        show(LIST.copy(rows = LIST.rows.filter { row -> row.pills.size > 1 }))
        val pills = LIST.rows.first { row -> row.pills.size > 1 }.pills.map { pill -> string(pill.label) }

        assertUnder(pills[0], pills[1], hasAnyAncestor(hasTestTag(AgentsTags.TARGET_ROWS)))
    }

    /** Asserts that [lower] starts below where [upper] ends, each found among the nodes [among] keeps. */
    private fun assertUnder(upper: String, lower: String, among: SemanticsMatcher = hasText("", substring = true)) {
        val (above, below) = listOf(upper, lower).map { text ->
            compose.onNode(hasText(text) and among, useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        }
        assertTrue("$lower starts at ${below.top}, $upper ends at ${above.bottom}", below.top >= above.bottom)
    }

    private fun show(targets: TargetsUiState, side: AgentsSide = AgentsSide.TARGETS) {
        compose.setContent {
            StrideTheme(darkTheme = false) {
                AgentsScreen(
                    state = Agents.state(side = side),
                    targets = targets,
                    goals = GoalsUiState(),
                    actions = AgentsActions(
                        onOpenTarget = { row -> opened += row },
                        onRefreshTargets = { refreshes += 1 }
                    ),
                    timeZone = TimeZone.getTimeZone("UTC")
                )
            }
        }
    }

    private fun rowTexts(tag: String, index: Int): List<String> = compose.onAllNodesWithTag(tag)[index]
        .fetchSemanticsNode()
        .config[SemanticsProperties.Text]
        .map { text -> text.text }

    private fun string(id: Int, vararg args: Any): String = context.getString(id, *args)

    private companion object {
        val LIST = TargetsUiState(
            rows = Targets.all.map(TargetRowContent::of),
            fetchedAt = Targets.fetchedAt,
            hasAnswer = true
        )
    }
}
