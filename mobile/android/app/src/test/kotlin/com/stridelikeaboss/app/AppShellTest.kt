package com.stridelikeaboss.app

import android.content.Context
import androidx.activity.ComponentActivity
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.getBoundsInRoot
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.height
import androidx.compose.ui.unit.width
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.COUNT_BADGE_TAG
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * What the shell shows for each state the router gives it, what TalkBack
 * reads, and which action each control sends. The router's own decisions are
 * in [AppRouterTest].
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h914dp-xxhdpi")
class AppShellTest {
    @get:Rule
    val compose = createAndroidComposeRule<ComponentActivity>()

    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val actions = RecordingShellActions()

    @Before
    fun checkAccessibility() {
        compose.enableAccessibilityChecks()
    }

    private fun show(state: ShellState) {
        compose.setContent { StrideTheme { AppShell(state, actions) } }
    }

    private fun string(id: Int): String = context.getString(id)

    private fun waiting(count: Int): String =
        context.resources.getQuantityString(DesignR.plurals.goal_waiting_on_you, count, count)

    private fun destination(destination: Destination): SemanticsNodeInteraction =
        compose.onNode(hasText(string(destination.label)) and hasClickAction())

    @Test
    fun `the bar shows Now, Review, Boards and Agents in that order with Now selected`() {
        show(ShellState())

        val labels = compose.onAllNodes(hasClickAction() and hasSelectable()).fetchSemanticsNodes().map { node ->
            node.config[SemanticsProperties.Text].joinToString()
        }
        assertEquals(
            listOf(
                DesignR.string.tab_now,
                DesignR.string.tab_review,
                DesignR.string.tab_boards,
                DesignR.string.tab_agents
            )
                .map(::string),
            labels
        )
        destination(Destination.NOW).assertIsSelected()
        destination(Destination.REVIEW).assertIsNotSelected()
    }

    @Test
    fun `the top bar's title is the selected destination's name, read as a heading`() {
        show(ShellState(selected = Destination.BOARDS))

        compose.onNode(isHeading() and hasText(string(DesignR.string.tab_boards))).assertIsDisplayed()
    }

    @Test
    fun `tapping a destination selects it`() {
        show(ShellState())

        destination(Destination.AGENTS).performClick()

        assertEquals(listOf("select AGENTS"), actions.calls)
    }

    @Test
    fun `the Now badge shows the count and Now reads it in words`() {
        show(ShellState(waiting = 4))

        compose.onAllNodesWithTag(COUNT_BADGE_TAG, useUnmergedTree = true).assertCountEquals(1)
        destination(Destination.NOW).assert(hasStateDescription(waiting(4)))
        compose.onAllNodes(hasText("4")).assertCountEquals(0)
    }

    @Test
    fun `a new state after the first frame shows its selection, title and badge`() {
        var state by mutableStateOf(ShellState())
        compose.setContent { StrideTheme { AppShell(state, actions) } }

        state = ShellState(selected = Destination.REVIEW, waiting = 4)

        destination(Destination.REVIEW).assertIsSelected()
        compose.onNode(isHeading() and hasText(string(DesignR.string.tab_review))).assertIsDisplayed()
        destination(Destination.NOW).assert(hasStateDescription(waiting(4)))
    }

    @Test
    fun `a zero count hides the badge and Now reads no count`() {
        show(ShellState(waiting = 0))

        compose.onAllNodesWithTag(COUNT_BADGE_TAG, useUnmergedTree = true).assertCountEquals(0)
        destination(Destination.NOW).assert(SemanticsMatcher.keyNotDefined(SemanticsProperties.StateDescription))
    }

    @Test
    fun `Now's first screen shows the avatar, which opens Settings, and New task, which opens its sheet`() {
        show(ShellState(person = PERSON))

        compose.onNodeWithContentDescription(string(DesignR.string.shell_settings)).performClick()
        compose.onNode(hasText(string(DesignR.string.shell_new_task)) and hasClickAction()).performClick()

        assertEquals(listOf("open settings", "open new task"), actions.calls)
    }

    @Test
    fun `TalkBack reads the avatar as Settings and not the person's name`() {
        show(ShellState(person = PERSON))

        compose.onNodeWithContentDescription(PERSON, substring = true).assertDoesNotExist()
    }

    @Test
    fun `another destination shows neither the avatar nor New task`() {
        show(ShellState(selected = Destination.REVIEW, person = PERSON))

        compose.onNodeWithContentDescription(string(DesignR.string.shell_settings)).assertDoesNotExist()
        compose.onNode(hasText(string(DesignR.string.shell_new_task))).assertDoesNotExist()
    }

    @Test
    fun `a pushed route shows a back arrow labelled Back in place of the avatar and New task`() {
        show(onBoard())

        compose.onNodeWithContentDescription(string(DesignR.string.shell_settings)).assertDoesNotExist()
        compose.onNode(hasText(string(DesignR.string.shell_new_task))).assertDoesNotExist()
        compose.onNodeWithContentDescription(string(DesignR.string.shell_back)).performClick()

        assertEquals(listOf("back"), actions.calls)
    }

    @Test
    fun `a first screen shows no back arrow`() {
        show(ShellState(selected = Destination.BOARDS))

        compose.onNodeWithContentDescription(string(DesignR.string.shell_back)).assertDoesNotExist()
    }

    @Test
    fun `system back on another destination's first screen goes back`() {
        show(ShellState(selected = Destination.REVIEW))

        compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }

        assertEquals(listOf("back"), actions.calls)
    }

    @Test
    fun `system back on a pushed route goes back`() {
        show(onBoard())

        compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }

        assertEquals(listOf("back"), actions.calls)
    }

    @Test
    fun `system back on Now's first screen leaves the app to Android`() {
        show(ShellState())

        assertTrue(!compose.activity.onBackPressedDispatcher.hasEnabledCallbacks())
    }

    @Test
    fun `Settings covers the shell with its title and a back arrow labelled Back to Now`() {
        show(ShellState(settingsOpen = true))

        compose.onNode(isHeading() and hasText(string(DesignR.string.shell_settings))).assertIsDisplayed()
        compose.onNode(hasText(string(DesignR.string.tab_review))).assertDoesNotExist()
        compose.onNodeWithContentDescription(string(DesignR.string.shell_back_to_now)).performClick()

        assertEquals(listOf("back"), actions.calls)
    }

    @Test
    fun `system back in Settings goes back`() {
        show(ShellState(settingsOpen = true))

        compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }

        assertEquals(listOf("back"), actions.calls)
    }

    @Test
    fun `the New task sheet shows its title and below it a Cancel button that closes it`() {
        show(ShellState(sheet = ShellSheet.NEW_TASK))

        val title = compose.onNode(isHeading() and hasText(string(DesignR.string.shell_new_task)))
        val cancel = compose.onNode(hasText(string(DesignR.string.capture_cancel)) and hasClickAction())
        title.assertIsDisplayed()
        assertTrue(cancel.getBoundsInRoot().top >= title.getBoundsInRoot().bottom)
        cancel.performClick()

        assertEquals(listOf("close sheet"), actions.calls)
    }

    @Test
    fun `each destination, the avatar and New task are at least 48 dp each way`() {
        show(ShellState(person = PERSON))

        val targets =
            Destination.entries.map { destination(it) } +
                compose.onNodeWithContentDescription(string(DesignR.string.shell_settings)) +
                compose.onNode(hasText(string(DesignR.string.shell_new_task)) and hasClickAction())
        val small = targets.map { it.getUnclippedBoundsInRoot() }.filter { it.width < 48.dp || it.height < 48.dp }
        assertEquals(emptyList<Any>(), small)
    }

    @Test
    fun `the New task sheet's Cancel is at least 48 dp each way`() {
        show(ShellState(sheet = ShellSheet.NEW_TASK))

        val cancel =
            compose.onNode(hasText(string(DesignR.string.capture_cancel)) and hasClickAction())
                .getUnclippedBoundsInRoot()
        assertTrue("$cancel", cancel.width >= 48.dp && cancel.height >= 48.dp)
    }

    @Test
    fun `the back arrow is at least 48 dp each way`() {
        show(onBoard())

        val back = compose.onNodeWithContentDescription(string(DesignR.string.shell_back)).getUnclippedBoundsInRoot()
        assertTrue("$back", back.width >= 48.dp && back.height >= 48.dp)
    }

    private fun onBoard(): ShellState = ShellState(
        selected = Destination.BOARDS,
        stacks = ShellState.ROOTS + (
            Destination.BOARDS to listOf(
                ShellRoute.Home(Destination.BOARDS),
                ShellRoute.Board(BOARD_ID, BoardColumn.BACKLOG)
            )
            )
    )

    private fun hasSelectable(): SemanticsMatcher = SemanticsMatcher.keyIsDefined(SemanticsProperties.Selected)

    private fun hasStateDescription(reading: String): SemanticsMatcher =
        SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, reading)

    private companion object {
        const val PERSON = "Alex Example"
        const val BOARD_ID = 7L
    }
}

/** Records each action the shell sends, by name. */
internal class RecordingShellActions : ShellActions {
    val calls = mutableListOf<String>()

    override fun select(destination: Destination) {
        calls += "select $destination"
    }

    override fun back(): Boolean {
        calls += "back"
        return true
    }

    override fun openSettings() {
        calls += "open settings"
    }

    override fun openNewTask() {
        calls += "open new task"
    }

    override fun closeSheet() {
        calls += "close sheet"
    }
}
