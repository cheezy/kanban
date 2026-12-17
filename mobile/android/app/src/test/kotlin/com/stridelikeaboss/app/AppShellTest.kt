package com.stridelikeaboss.app

import android.content.Context
import android.view.ViewGroup
import androidx.activity.ComponentActivity
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.R as MaterialR
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.getBoundsInRoot
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasAnyDescendant
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.isRoot
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.height
import androidx.compose.ui.unit.sp
import androidx.compose.ui.unit.width
import androidx.core.graphics.Insets
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.COUNT_BADGE_TAG
import com.stridelikeaboss.feature.boards.TaskTarget
import kotlin.math.roundToInt
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowDialog

/**
 * What the shell shows for each state the router gives it, what TalkBack
 * reads, and which action each control sends; and that it draws the bar, the
 * rail and the New task sheet at the sizes, colours and insets the
 * AndroidMain, AndroidTabletReview and AndroidCapture boards give, each test's
 * name saying which value it holds. The router's own decisions are in
 * [AppRouterTest].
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
    fun `a review pushed on a phone hides the bar, as AndroidReview draws it`() {
        val review = listOf(ShellRoute.Home(Destination.NOW), ShellRoute.Review(taskId = 42))
        show(ShellState(stacks = ShellState.ROOTS + (Destination.NOW to review)))

        compose.onAllNodes(hasClickAction() and hasSelectable()).assertCountEquals(0)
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
        show(pushed())

        compose.onNodeWithContentDescription(string(DesignR.string.shell_settings)).assertDoesNotExist()
        compose.onNode(hasText(string(DesignR.string.shell_new_task))).assertDoesNotExist()
        compose.onNodeWithContentDescription(string(DesignR.string.shell_back)).performClick()

        assertEquals(listOf("back"), actions.calls)
    }

    @Test
    fun `a task opened from a board shows under Task with Back to Boards and no bar, as AndroidTask draws`() {
        val target = TaskTarget(TASK_ID, boardId = BOARD_ID, opensAtComments = true)
        val stack = listOf(ShellRoute.Home(Destination.BOARDS), ShellRoute.Task(target))
        var shown: TaskTarget? = null
        compose.setContent {
            StrideTheme {
                AppShell(
                    ShellState(
                        selected = Destination.BOARDS,
                        stacks = ShellState.ROOTS + (Destination.BOARDS to stack)
                    ),
                    actions,
                    task = { opened -> shown = opened }
                )
            }
        }

        assertEquals(target, shown)
        compose.onNode(isHeading() and hasText(string(DesignR.string.task_title))).assertIsDisplayed()
        compose.onAllNodes(hasClickAction() and hasSelectable()).assertCountEquals(0)
        compose.onNodeWithContentDescription(string(DesignR.string.shell_back_to_boards)).performClick()
        assertEquals(listOf("back"), actions.calls)
    }

    @Test
    fun `the Boards destination's first screen is the Boards screen`() {
        var shown = false
        compose.setContent {
            StrideTheme {
                AppShell(ShellState(selected = Destination.BOARDS), actions, boards = { shown = true })
            }
        }

        assertTrue(shown)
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
        show(pushed())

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
    fun `the New task sheet's drag handle is at least 48 dp each way`() {
        show(ShellState(sheet = ShellSheet.NEW_TASK))

        val handle = compose.onNodeWithContentDescription(dragHandle()).getUnclippedBoundsInRoot()
        assertTrue("$handle", handle.width >= 48.dp && handle.height >= 48.dp)
    }

    @Test
    fun `the New task sheet's grabber has the design's 18 dp above it and 18 dp below it to the title`() {
        show(ShellState(sheet = ShellSheet.NEW_TASK))

        val handle = compose.onNodeWithContentDescription(dragHandle()).getUnclippedBoundsInRoot()
        val grabber =
            compose.onNodeWithContentDescription(dragHandle(), useUnmergedTree = true).getUnclippedBoundsInRoot()
        val title =
            compose.onNode(isHeading() and hasText(string(DesignR.string.shell_new_task))).getUnclippedBoundsInRoot()
        assertEquals(
            listOf(18f, 18f),
            listOf(grabber.top - handle.top, title.top - grabber.bottom).map { it.value.roundToInt().toFloat() }
        )
    }

    @Test
    fun `the New task sheet's Cancel sits directly on the system's navigation bar`() {
        show(ShellState(sheet = ShellSheet.NEW_TASK))
        compose.runOnUiThread {
            val view = ShadowDialog.getLatestDialog().window!!.decorView
            val px = (SYSTEM_BAR.value * compose.activity.resources.displayMetrics.density).roundToInt()
            val insets = WindowInsetsCompat.Builder()
                .setInsets(WindowInsetsCompat.Type.navigationBars(), Insets.of(0, 0, 0, px))
                .build()
            ViewCompat.dispatchApplyWindowInsets(view, insets)
        }

        val sheetRoot = compose.onAllNodes(isRoot()).fetchSemanticsNodes().last().boundsInRoot
        val cancel =
            compose.onNode(hasText(string(DesignR.string.capture_cancel)) and hasClickAction())
                .getUnclippedBoundsInRoot()
        val below = with(compose.density) { (sheetRoot.bottom - cancel.bottom.toPx()).toDp() }
        assertEquals(SYSTEM_BAR.value.roundToInt(), below.value.roundToInt())
    }

    @Test
    fun `the New task sheet's title is the design's 22 sp line at a line height of 1_45`() {
        show(ShellState(sheet = ShellSheet.NEW_TASK))

        val title =
            compose.onNode(isHeading() and hasText(string(DesignR.string.shell_new_task))).getUnclippedBoundsInRoot()
        assertEquals(32, title.height.value.roundToInt())
    }

    @Test
    fun `the bar's destinations sit directly on the system's navigation bar`() {
        show(ShellState())
        compose.runOnUiThread {
            val view = compose.activity.findViewById<ViewGroup>(android.R.id.content).getChildAt(0)
            val px = (SYSTEM_BAR.value * compose.activity.resources.displayMetrics.density).roundToInt()
            val insets = WindowInsetsCompat.Builder()
                .setInsets(WindowInsetsCompat.Type.navigationBars(), Insets.of(0, 0, 0, px))
                .build()
            ViewCompat.dispatchApplyWindowInsets(view, insets)
        }

        val bottom = compose.onRoot().getUnclippedBoundsInRoot().bottom
        val now = destination(Destination.NOW).getUnclippedBoundsInRoot()
        assertEquals(SYSTEM_BAR.value.roundToInt(), (bottom - now.bottom).value.roundToInt())
    }

    @Test
    @Config(qualifiers = TABLET)
    fun `the rail is 88 dp, a 56 dp New task 24 dp down and 32 dp above 80 dp destinations 12 dp apart and 4 dp in`() {
        show(ShellState(selected = Destination.REVIEW))

        val newTask = compose.onNodeWithContentDescription(string(DesignR.string.shell_new_task))
            .getUnclippedBoundsInRoot()
        val (now, review) = listOf(Destination.NOW, Destination.REVIEW).map {
            destination(it).getUnclippedBoundsInRoot()
        }
        assertEquals(
            listOf(24, 56, 56, 32, 12, 80, 4, 4),
            listOf(
                newTask.top,
                newTask.width,
                newTask.height,
                now.top - newTask.bottom,
                review.top - now.bottom,
                now.width,
                now.left,
                RAIL_WIDTH - now.right
            ).map { it.value.roundToInt() }
        )
    }

    @Test
    fun `on the phone Review keeps the top bar and draws its queue narrow`() {
        var drawnWide: Boolean? = null
        compose.setContent {
            StrideTheme { AppShell(ShellState(selected = Destination.REVIEW), actions, review = { drawnWide = it }) }
        }

        compose.onNode(isHeading() and hasText(string(Destination.REVIEW.label))).assertIsDisplayed()
        assertEquals(false, drawnWide)
    }

    @Test
    @Config(qualifiers = TABLET)
    fun `beside the rail Review's first screen has no top bar and draws its queue wide`() {
        var drawnWide: Boolean? = null
        compose.setContent {
            StrideTheme { AppShell(ShellState(selected = Destination.REVIEW), actions, review = { drawnWide = it }) }
        }

        compose.onAllNodes(isHeading() and hasText(string(Destination.REVIEW.label))).assertCountEquals(0)
        assertEquals(true, drawnWide)
    }

    @Test
    @Config(qualifiers = TABLET)
    fun `beside the rail another destination keeps the top bar`() {
        show(ShellState(selected = Destination.BOARDS))

        compose.onNode(isHeading() and hasText(string(DesignR.string.tab_boards))).assertIsDisplayed()
    }

    @Test
    @Config(qualifiers = TABLET)
    fun `the rail is surface-2`() {
        var surface2 = Color.Unspecified
        compose.setContent {
            StrideTheme {
                surface2 = MaterialTheme.colorScheme.surfaceContainer
                AppShell(ShellState(), actions)
            }
        }

        val image = compose.onRoot().captureToImage().toPixelMap()
        val density = compose.activity.resources.displayMetrics.density
        val below = destination(Destination.AGENTS).getUnclippedBoundsInRoot().bottom + 24.dp
        assertEquals(surface2, image[(2.dp.value * density).roundToInt(), (below.value * density).roundToInt()])
    }

    @Test
    @Config(qualifiers = TABLET)
    fun `the rail's New task, read as New task, opens its sheet from another destination`() {
        show(ShellState(selected = Destination.BOARDS))

        compose.onNodeWithContentDescription(string(DesignR.string.shell_new_task)).performClick()

        assertEquals(listOf("open new task"), actions.calls)
    }

    @Test
    @Config(qualifiers = TABLET)
    fun `beside the rail there is no other New task button`() {
        show(ShellState())

        compose.onAllNodes(hasText(string(DesignR.string.shell_new_task))).assertCountEquals(0)
        compose.onAllNodesWithContentDescription(string(DesignR.string.shell_new_task)).assertCountEquals(1)
    }

    @Test
    @Config(qualifiers = TABLET)
    fun `each rail destination is selectable, Review selected, and at least 48 dp each way`() {
        show(ShellState(selected = Destination.REVIEW))

        destination(Destination.REVIEW).assertIsSelected()
        destination(Destination.NOW).assertIsNotSelected()
        val small = Destination.entries.map { destination(it).getUnclippedBoundsInRoot() }
            .filter { it.width < 48.dp || it.height < 48.dp }
        assertEquals(emptyList<Any>(), small)
    }

    @Test
    @Config(qualifiers = TABLET)
    fun `TalkBack reads the rail's destinations as one group of tabs`() {
        show(ShellState())

        compose.onAllNodes(
            SemanticsMatcher.keyIsDefined(SemanticsProperties.SelectableGroup) and
                hasAnyDescendant(hasText(string(DesignR.string.tab_agents)))
        ).assertCountEquals(1)
    }

    @Test
    @Config(qualifiers = TABLET)
    fun `beside the rail the screen does not pad the system's start inset the rail already pads`() {
        show(ShellState())
        compose.runOnUiThread {
            val view = compose.activity.findViewById<ViewGroup>(android.R.id.content).getChildAt(0)
            val px = (START_INSET.value * compose.activity.resources.displayMetrics.density).roundToInt()
            val insets = WindowInsetsCompat.Builder()
                .setInsets(WindowInsetsCompat.Type.systemBars(), Insets.of(px, 0, 0, 0))
                .build()
            ViewCompat.dispatchApplyWindowInsets(view, insets)
        }

        val now = destination(Destination.NOW).getUnclippedBoundsInRoot()
        val title = compose.onNode(isHeading() and hasText(string(DesignR.string.tab_now))).getUnclippedBoundsInRoot()
        assertEquals(
            listOf(START_INSET + 4.dp, START_INSET + RAIL_WIDTH + 16.dp).map { it.value.roundToInt() },
            listOf(now.left, title.left).map { it.value.roundToInt() }
        )
    }

    @Test
    fun `on the bar a selected destination's name is ink and another's ink-3`() {
        var colors = emptyList<Color>()
        compose.setContent {
            StrideTheme {
                colors = listOf(MaterialTheme.colorScheme.onSurface, StrideTheme.colors.ink3)
                AppShell(ShellState(), actions)
            }
        }

        assertEquals(colors, listOf(Destination.NOW, Destination.BOARDS).map(::labelColor))
    }

    @Test
    @Config(qualifiers = TABLET)
    fun `on the rail a selected destination's name is ink and another's ink-3`() {
        var colors = emptyList<Color>()
        compose.setContent {
            StrideTheme {
                colors = listOf(MaterialTheme.colorScheme.onSurface, StrideTheme.colors.ink3)
                AppShell(ShellState(), actions)
            }
        }

        assertEquals(colors, listOf(Destination.NOW, Destination.BOARDS).map(::labelColor))
    }

    @Test
    fun `a destination's name is the design's 12 sp`() {
        show(ShellState())

        val label = compose.onNode(hasText(string(DesignR.string.tab_review)), useUnmergedTree = true)
        val layouts = mutableListOf<TextLayoutResult>()
        label.fetchSemanticsNode().config[SemanticsActions.GetTextLayoutResult].action?.invoke(layouts)
        assertEquals(12.sp, layouts.single().layoutInput.style.fontSize)
    }

    @Test
    fun `the bar's destinations are 80 dp with nothing below them but the system's inset`() {
        show(ShellState())

        val bottom = compose.onRoot().getUnclippedBoundsInRoot().bottom
        val now = destination(Destination.NOW).getUnclippedBoundsInRoot()
        assertEquals(
            listOf(80f, 0f),
            listOf(bottom - now.top, bottom - now.bottom).map { it.value.roundToInt().toFloat() }
        )
    }

    @Test
    fun `the back arrow is at least 48 dp each way`() {
        show(pushed())

        val back = compose.onNodeWithContentDescription(string(DesignR.string.shell_back)).getUnclippedBoundsInRoot()
        assertTrue("$back", back.width >= 48.dp && back.height >= 48.dp)
    }

    private fun pushed(): ShellState = ShellState(
        selected = Destination.REVIEW,
        stacks = ShellState.ROOTS + (
            Destination.REVIEW to listOf(
                ShellRoute.Home(Destination.REVIEW),
                ShellRoute.Review(TASK_ID)
            )
            )
    )

    /** Material's TalkBack label for a sheet's drag handle. */
    private fun dragHandle(): String = string(MaterialR.string.m3c_bottom_sheet_drag_handle_description)

    /** The colour a destination's name is drawn in, not the top bar's title of the same name. */
    private fun labelColor(destination: Destination): Color {
        val label = compose.onNode(hasText(string(destination.label)) and !isHeading(), useUnmergedTree = true)
        val layouts = mutableListOf<TextLayoutResult>()
        label.fetchSemanticsNode().config[SemanticsActions.GetTextLayoutResult].action?.invoke(layouts)
        return layouts.single().layoutInput.style.color
    }

    private fun hasSelectable(): SemanticsMatcher = SemanticsMatcher.keyIsDefined(SemanticsProperties.Selected)

    private fun hasStateDescription(reading: String): SemanticsMatcher =
        SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, reading)

    private companion object {
        const val PERSON = "Alex Example"
        const val BOARD_ID = 7
        const val TASK_ID = 2701
        const val TABLET = "w1280dp-h800dp-xhdpi"
        val SYSTEM_BAR = 48.dp
        val START_INSET = 40.dp
        val RAIL_WIDTH = 88.dp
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
