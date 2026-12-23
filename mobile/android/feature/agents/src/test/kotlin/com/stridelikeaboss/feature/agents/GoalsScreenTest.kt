package com.stridelikeaboss.feature.agents

import android.content.Context
import android.view.View
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertAll
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeDown
import androidx.core.view.accessibility.AccessibilityNodeInfoCompat
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.data.GoalsFilter
import com.stridelikeaboss.core.data.ListedGoal
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.testing.reloadWithTalkBack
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

@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h2000dp-xxhdpi")
class GoalsScreenTest {
    @get:Rule
    val compose = createComposeRule()

    private val context: Context = ApplicationProvider.getApplicationContext()
    private val opened = mutableListOf<ListedGoalContent>()
    private val chosen = mutableListOf<GoalsFilter>()
    private var mores = 0
    private var refreshes = 0
    private lateinit var view: View

    @Before
    fun checks() {
        compose.enableAccessibilityChecks()
    }

    @Test
    fun `a row reads its identifier, title, board and target as one button`() {
        show(Goals.state())

        assertEquals(listOf("G512", "Add paid seats to organizations", "Platform", "Q1 launch"), rowTexts(0))
        compose.onAllNodesWithTag(AgentsTags.GOAL_ROW).assertCountEquals(3).assertAll(hasClickAction())
    }

    @Test
    fun `a goal outside targets reads No target`() {
        show(Goals.state())

        assertEquals(string(DesignR.string.goals_no_target), rowTexts(2).last())
    }

    @Test
    fun `a failed hook and a done goal say so in words`() {
        show(Goals.state(goals = listOf(Goals.webhooks, Goals.invites)))

        assertTrue(string(DesignR.string.goal_hook_failed) in rowTexts(0))
        assertTrue(string(DesignR.string.goal_done) in rowTexts(1))
    }

    @Test
    fun `what waits on the person is read with its row`() {
        show(Goals.state())

        val read = compose.onAllNodesWithTag(AgentsTags.GOAL_ROW)[0].fetchSemanticsNode()
            .config[SemanticsProperties.ContentDescription]
        val waiting = context.resources.getQuantityString(DesignR.plurals.goal_waiting_on_you, 1, 1)
        assertTrue("$waiting is not in $read", waiting in read)
    }

    @Test
    fun `tapping a goal sends that goal`() {
        show(Goals.state())
        compose.onAllNodesWithTag(AgentsTags.GOAL_ROW)[1].performClick()

        assertEquals(listOf(Goals.webhooks.id), opened.map(ListedGoalContent::id))
    }

    @Test
    fun `two workspaces' goals with one identifier show and open apart`() {
        show(Goals.state(goals = listOf(Goals.seats, Goals.twin)))

        assertEquals(listOf("Platform", "Hosting"), List(2) { index -> rowTexts(index).first(BOARDS::contains) })
        compose.onAllNodesWithTag(AgentsTags.GOAL_ROW)[1].performClick()
        assertEquals(listOf(Goals.twin.id), opened.map(ListedGoalContent::id))
    }

    @Test
    fun `tapping a filter sends it`() {
        show(Goals.state())
        filter(DesignR.string.goal_done).performClick()
        filter(DesignR.string.goals_no_target).performClick()

        assertEquals(listOf(GoalsFilter.DONE, GoalsFilter.NO_TARGET), chosen)
    }

    @Test
    fun `the filters are one named group of radio buttons, one of them selected`() {
        show(Goals.state(goals = listOf(Goals.invites), filter = GoalsFilter.DONE))

        compose.onNodeWithContentDescription(string(DesignR.string.goals_filter_label)).assertIsDisplayed()
        filter(DesignR.string.goals_filter_open).assertIsNotSelected().assert(RADIO)
        filter(DesignR.string.goal_done).assertIsSelected().assert(RADIO)
        filter(DesignR.string.goals_no_target).assertIsNotSelected().assert(RADIO)
    }

    @Test
    fun `TalkBack hears Selected on the chosen filter`() {
        show(Goals.state())

        assertEquals("Selected", spokenState(DesignR.string.goals_filter_open))
    }

    @Test
    fun `TalkBack hears Not selected on another filter`() {
        show(Goals.state())

        assertEquals("Not selected", spokenState(DesignR.string.goals_no_target))
    }

    @Test
    fun `the filters read their counts`() {
        show(Goals.state())

        filter(DesignR.string.goals_filter_open).assert(hasText("6"))
        filter(DesignR.string.goal_done).assert(hasText("14"))
        filter(DesignR.string.goals_no_target).assert(hasText("2"))
    }

    @Test
    fun `the Goals chip of the switch counts the open goals`() {
        show(Goals.state(goals = listOf(Goals.invites), filter = GoalsFilter.DONE))

        compose.onNode(hasClickAction() and hasText(string(DesignR.string.agents_side_goals)) and hasText("6"))
            .assertIsDisplayed()
    }

    @Test
    fun `at 100% the three filters share a line`() {
        show(Goals.state())

        assertEquals(1, filterBounds().map(Rect::top).distinct().size)
    }

    @Test
    fun `at 200% the filters wrap onto a second line`() {
        RuntimeEnvironment.setFontScale(LARGEST)
        show(Goals.state())

        assertEquals(2, filterBounds().map(Rect::top).distinct().size)
    }

    @Test
    @Config(qualifiers = "de-w320dp-h2000dp-xxhdpi")
    fun `at 200% in German on a narrow phone every filter stays inside the screen`() {
        RuntimeEnvironment.setFontScale(LARGEST)
        show(Goals.state())

        val bar = compose.onNodeWithTag(AgentsTags.GOALS_FILTERS).fetchSemanticsNode().boundsInRoot
        val outside = filterBounds().filter { chip -> chip.left < bar.left || chip.right > bar.right }
        assertEquals(emptyList<Rect>(), outside)
    }

    @Test
    fun `at 200% no filter overlaps another`() {
        RuntimeEnvironment.setFontScale(LARGEST)
        show(Goals.state())

        val chips = filterBounds()
        val overlapping = chips.filterIndexed { index, chip -> chips.drop(index + 1).any(chip::overlaps) }
        assertEquals(emptyList<Rect>(), overlapping)
    }

    @Test
    fun `the filters are 48 dp under the switch so their touch areas do not overlap`() {
        show(Goals.state())

        val side = compose.onNode(hasClickAction() and hasText(string(DesignR.string.agents_side_goals)))
        val pitch = filterBounds().first().top - side.fetchSemanticsNode().boundsInRoot.top
        assertTrue("the filters are $pitch px under the switch", pitch >= targetPx())
    }

    @Test
    @Config(qualifiers = "w240dp-h2000dp-xxhdpi")
    fun `two lines of filters are 48 dp apart so their touch areas do not overlap`() {
        show(Goals.state())

        val lines = filterBounds().map(Rect::top).distinct()
        assertEquals(2, lines.size)
        assertTrue("the lines are at $lines px", lines.last() - lines.first() >= targetPx())
    }

    @Test
    fun `an empty filter reads No goals match this filter`() {
        show(Goals.state(goals = emptyList(), filter = GoalsFilter.NO_TARGET))

        compose.onNodeWithTag(AgentsTags.GOALS_EMPTY).assertIsDisplayed()
        compose.onNode(hasText("No goals match this filter.")).assertIsDisplayed()
        compose.onAllNodesWithTag(AgentsTags.GOAL_ROW).assertCountEquals(0)
    }

    @Test
    fun `an empty filter keeps the filters to leave it by`() {
        show(Goals.state(goals = emptyList(), filter = GoalsFilter.NO_TARGET))
        filter(DesignR.string.goals_filter_open).performClick()

        assertEquals(listOf(GoalsFilter.OPEN), chosen)
    }

    @Test
    fun `a filter whose count is 0 shows the 0`() {
        val counts = Goals.counts.copy(noTarget = 0)
        show(Goals.state(goals = emptyList(), filter = GoalsFilter.NO_TARGET).copy(counts = counts))

        filter(DesignR.string.goals_no_target).assert(hasText("0"))
    }

    @Test
    fun `Show more shows only when the filter has another page`() {
        show(Goals.state())

        compose.onAllNodesWithTag(AgentsTags.GOALS_MORE).assertCountEquals(0)
    }

    @Test
    fun `tapping Show more asks for the next page`() {
        show(Goals.state(nextPage = 2))
        compose.onNodeWithTag(AgentsTags.GOALS_MORE).assertIsEnabled().performClick()

        assertEquals(1, mores)
    }

    @Test
    fun `Show more waits while the next page is on its way`() {
        show(Goals.state(nextPage = 2).changing(GoalsFilter.OPEN) { list -> list.copy(loadingMore = true) })

        compose.onNodeWithTag(AgentsTags.GOALS_MORE).assertIsNotEnabled()
    }

    @Test
    fun `loading shows the skeleton read as one label under the filters`() {
        show(GoalsUiState())

        compose.onNodeWithContentDescription(string(DesignR.string.goals_loading)).assertIsDisplayed()
        compose.onNodeWithTag(AgentsTags.GOALS_FILTERS).assertIsDisplayed()
    }

    @Test
    fun `offline with nothing of the filter saved says so`() {
        show(GoalsUiState(online = false))

        compose.onNodeWithTag(AgentsTags.GOALS_NOTHING_SAVED).assertIsDisplayed()
    }

    @Test
    fun `offline the saved goals show under the banner with their fetch time`() {
        show(Goals.state().copy(online = false))

        compose.onNode(hasText(string(DesignR.string.offline_banner, "2:00 PM"))).assertIsDisplayed()
        compose.onAllNodesWithTag(AgentsTags.GOAL_ROW).assertCountEquals(3)
    }

    @Test
    fun `a pull on Goals refreshes the goals`() {
        show(Goals.state())
        compose.onNodeWithTag(AgentsTags.LIST).performTouchInput { swipeDown() }
        compose.waitForIdle()

        assertEquals(1, refreshes)
    }

    @Test
    fun `TalkBack's Reload on Goals refreshes the goals with no pull`() {
        show(Goals.state())
        compose.reloadWithTalkBack("Reload")

        assertEquals(1, refreshes)
    }

    @Test
    fun `a row is at least 48 dp tall`() {
        val bare: ListedGoal = Goals.docs
        show(Goals.state(goals = listOf(bare)))

        val row = compose.onAllNodesWithTag(AgentsTags.GOAL_ROW)[0].fetchSemanticsNode()
        assertTrue(row.size.height >= targetPx())
    }

    private fun targetPx(): Float = TARGET_DP * compose.density.density

    private fun show(goals: GoalsUiState) {
        compose.setContent {
            view = LocalView.current
            StrideTheme(darkTheme = false) {
                AgentsScreen(
                    state = Agents.state(side = AgentsSide.GOALS),
                    targets = TargetsUiState(),
                    goals = goals,
                    actions = AgentsActions(
                        onRefreshGoals = { refreshes += 1 },
                        goals = GoalsActions(
                            onSelect = { filter -> chosen += filter },
                            onOpen = { row -> opened += row },
                            onShowMore = { mores += 1 }
                        )
                    ),
                    timeZone = TimeZone.getTimeZone("UTC")
                )
            }
        }
    }

    @Test
    @Config(qualifiers = "de-w255dp-h2000dp-xxhdpi")
    fun `in the narrowest column a long filter's label breaks to leave its count room`() {
        RuntimeEnvironment.setFontScale(LARGEST)
        show(Goals.state())
        val widths = listOf("14", "2").map { count ->
            compose.onNode(
                hasAnyAncestor(hasTestTag(AgentsTags.GOALS_FILTERS)) and hasText(count),
                useUnmergedTree = true
            ).fetchSemanticsNode().size.width
        }

        // The digits have one width, so a whole 2 is half of the roomy Done chip's 14.
        assertEquals(widths[0] / 2f, widths[1].toFloat(), 1f)
    }

    private fun filter(label: Int) = compose.onNode(
        hasAnyAncestor(hasTestTag(AgentsTags.GOALS_FILTERS)) and hasText(string(label))
    )

    private fun filterBounds(): List<Rect> = LABELS.map { label -> filter(label).fetchSemanticsNode().boundsInRoot }

    /** The state description Compose hands TalkBack for a filter's chip. */
    private fun spokenState(label: Int): String? {
        val id = filter(label).fetchSemanticsNode().id
        val info = requireNotNull(view.accessibilityNodeProvider.createAccessibilityNodeInfo(id))
        return AccessibilityNodeInfoCompat.wrap(info).stateDescription?.toString()
    }

    private fun rowTexts(index: Int): List<String> = compose.onAllNodesWithTag(AgentsTags.GOAL_ROW)[index]
        .fetchSemanticsNode()
        .config[SemanticsProperties.Text]
        .map { text -> text.text }

    private fun string(id: Int, vararg args: Any): String = context.getString(id, *args)

    private companion object {
        const val LARGEST = 2f
        const val TARGET_DP = 48
        val BOARDS = setOf("Platform", "Hosting")
        val LABELS = listOf(DesignR.string.goals_filter_open, DesignR.string.goal_done, DesignR.string.goals_no_target)
        val RADIO = SemanticsMatcher("is a radio button") { node ->
            node.config.getOrNull(SemanticsProperties.Role) == Role.RadioButton
        }
    }
}
