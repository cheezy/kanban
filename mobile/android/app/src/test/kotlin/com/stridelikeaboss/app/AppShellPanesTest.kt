package com.stridelikeaboss.app

import android.content.Context
import android.view.ViewGroup
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasScrollAction
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.width
import androidx.core.graphics.Insets
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.app.StubApp.Companion.PHONE_ON_ITS_SIDE
import com.stridelikeaboss.app.StubApp.Companion.TABLET
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.feature.boards.TaskTarget
import kotlin.math.roundToInt
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * The shell beside the rail: the rail's Settings row, the status columns with
 * their own bars and back, and a window resized across 600 dp without a new
 * activity, which Android does for a size no resource folder names.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = TABLET)
class AppShellPanesTest {
    @get:Rule
    val compose = createAndroidComposeRule<ComponentActivity>()

    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val actions = RecordingShellActions()
    private var shell by mutableStateOf(ShellState())
    private var rail by mutableStateOf(true)
    private val opened = mutableListOf<String>()
    private val closed = mutableListOf<String>()

    private fun string(id: Int): String = context.getString(id)

    /** Shows the shell over [over] on the Agents destination, each screen keeping when it opens and closes. */
    private fun show(vararg over: ShellRoute) {
        shell = agents(*over)
        val screens = ShellAgents(
            home = { Screen(LIST) },
            goal = { id -> Screen("goal $id") },
            target = { id -> Screen("target $id") }
        )
        compose.setContent {
            StrideTheme {
                AppShell(
                    shell,
                    actions,
                    review = { Screen("queue") },
                    reviewWorkspace = { picked -> Screen("workspace $picked") },
                    reviewDetail = { id -> Screen("review $id") },
                    reviewFile = { id, index -> Screen("file $id $index") },
                    task = { target -> Screen("task ${target.taskId}") },
                    agents = screens,
                    showsRail = rail
                )
            }
        }
    }

    @Composable
    private fun Screen(name: String) {
        DisposableEffect(name) {
            opened += name
            onDispose { closed += name }
        }
        Column(Modifier.testTag(name).verticalScroll(rememberScrollState())) {
            Text(name)
            Text(LAST_LINE, Modifier.height(TALL))
            Text("$name end")
        }
    }

    private fun agents(vararg over: ShellRoute) = ShellState(
        selected = Destination.AGENTS,
        stacks = ShellState.ROOTS + (Destination.AGENTS to listOf(ShellRoute.Home(Destination.AGENTS)) + over)
    )

    private val settings
        get() = compose.onNode(hasText(string(DesignR.string.shell_settings)) and hasClickAction())

    @Test
    fun `Settings is the rail's last row, 24 dp above its foot, and opens Settings`() {
        show()

        val row = settings.getUnclippedBoundsInRoot()
        val foot = compose.onNodeWithTag(RAIL_TAG).getUnclippedBoundsInRoot().bottom
        assertEquals(listOf(80, 24), listOf(row.width, foot - row.bottom).map { it.value.roundToInt() })
        settings.performClick()
        assertEquals(listOf("open settings"), actions.calls)
    }

    @Test
    fun `TalkBack reads Settings as a button outside the destinations' tabs`() {
        show()

        val inTabs = hasAnyAncestor(SemanticsMatcher.keyIsDefined(SemanticsProperties.SelectableGroup))
        compose.onAllNodes(hasText(string(DesignR.string.shell_settings)) and inTabs).assertCountEquals(0)
    }

    @Test
    @Config(qualifiers = PHONE_ON_ITS_SIDE)
    fun `on a phone on its side the rail scrolls to Settings`() {
        show()

        settings.performScrollTo().assertIsDisplayed()
        compose.onAllNodes(hasTestTag(RAIL_TAG) and hasScrollAction()).assertCountEquals(1)
    }

    @Test
    fun `beside the rail Now's bar has no avatar`() {
        show()
        shell = ShellState(person = "Alex Example")

        compose.onNodeWithContentDescription(string(DesignR.string.shell_settings)).assertDoesNotExist()
        compose.onNode(isHeading() and hasText(string(DesignR.string.tab_now))).assertIsDisplayed()
    }

    @Test
    fun `the list and the picked target each have a bar of their own, and neither goes back`() {
        show(TARGET)

        compose.onNode(isHeading() and hasText(string(DesignR.string.tab_agents))).assertIsDisplayed()
        compose.onNode(isHeading() and hasText(string(DesignR.string.target_title))).assertIsDisplayed()
        compose.onNodeWithContentDescription(string(DesignR.string.shell_back_to_targets)).assertDoesNotExist()
    }

    @Test
    fun `a goal over its target goes back from its own bar`() {
        show(TARGET, GOAL)

        compose.onNodeWithContentDescription(string(DesignR.string.shell_back_to_target)).performClick()

        assertEquals(listOf("back"), actions.calls)
    }

    @Test
    fun `a task beside the list has its own bar, which goes back`() {
        show(TARGET, TASK)

        compose.onNode(isHeading() and hasText(string(DesignR.string.task_title))).assertIsDisplayed()
        compose.onNodeWithTag(LIST).assertIsDisplayed()
        compose.onNodeWithContentDescription(string(DesignR.string.shell_back)).performClick()
        assertEquals(listOf("back"), actions.calls)
    }

    @Test
    fun `system back over a picked target goes back once`() {
        show(TARGET)

        compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }

        assertEquals(listOf("back"), actions.calls)
    }

    @Test
    fun `system back over a goal opened from its target goes back once`() {
        show(TARGET, GOAL)

        compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }

        assertEquals(listOf("back"), actions.calls)
    }

    @Test
    fun `system back over a task goes back once`() {
        show(TARGET, TASK)

        compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }

        assertEquals(listOf("back"), actions.calls)
    }

    @Test
    fun `picking another target puts it in the detail's place at once and keeps the list`() {
        show(TARGET)
        compose.waitForIdle()

        compose.mainClock.autoAdvance = false
        shell = agents(ShellRoute.Target(OTHER))
        compose.waitForIdle()
        repeat(FRAMES) { compose.mainClock.advanceTimeByFrame() }

        compose.onNodeWithTag("target $OTHER").assertIsDisplayed()
        assertEquals(listOf("target 31"), closed)
    }

    @Test
    fun `a window narrowed in place shows the picked target alone, and widened again the list beside it`() {
        show(TARGET)

        rail = false
        compose.onNodeWithTag("target 31").assertIsDisplayed()
        compose.onNodeWithTag(LIST).assertDoesNotExist()

        rail = true
        compose.onNodeWithTag("target 31").assertIsDisplayed()
        compose.onNodeWithTag(LIST).assertIsDisplayed()
    }

    @Test
    fun `a window resized in place never closes an open review`() {
        show(GOAL, REVIEW)
        opened.clear()

        rail = false
        compose.waitForIdle()
        rail = true
        compose.waitForIdle()

        compose.onNodeWithTag("review 2701").assertIsDisplayed()
        assertTrue("$closed $opened", closed.isEmpty() && opened.isEmpty())
    }

    @Test
    fun `a window resized in place never closes an open file`() {
        show(GOAL, REVIEW, ShellRoute.ReviewFile(TASK_ID, 1))
        opened.clear()

        rail = false
        compose.waitForIdle()
        rail = true
        compose.waitForIdle()

        compose.onNodeWithTag("file 2701 1").assertIsDisplayed()
        assertTrue("$closed $opened", closed.isEmpty() && opened.isEmpty())
    }

    @Test
    fun `back from a review shows its goal where it was scrolled to`() {
        show(GOAL)
        compose.onNodeWithText("goal 512 end").performScrollTo().assertIsDisplayed()

        shell = agents(GOAL, REVIEW)
        compose.waitForIdle()
        shell = agents(GOAL)
        compose.waitForIdle()

        compose.onNodeWithText("goal 512 end").assertIsDisplayed()
    }

    @Test
    fun `the status columns run under the system's bar at the bottom`() {
        show(TARGET)
        drawSystemBar()

        val bottoms = listOf(LIST, "target 31").map { compose.onNodeWithTag(it).getUnclippedBoundsInRoot().bottom }
        val window = compose.onRoot().getUnclippedBoundsInRoot().bottom
        assertEquals(listOf(window, window), bottoms)
    }

    private fun drawSystemBar() {
        compose.waitForIdle()
        compose.runOnUiThread {
            val view = compose.activity.findViewById<ViewGroup>(android.R.id.content).getChildAt(0)
            val insets = WindowInsetsCompat.Builder()
                .setInsets(WindowInsetsCompat.Type.navigationBars(), Insets.of(0, 0, 0, SYSTEM_BAR_PX))
                .build()
            ViewCompat.dispatchApplyWindowInsets(view, insets)
        }
    }

    @Test
    fun `beside the rail a picked review shows in the workspace, and folded in place on its own`() {
        show()
        shell = review(REVIEW)
        compose.onNodeWithTag("workspace 2701").assertIsDisplayed()
        compose.onNodeWithTag("review 2701").assertDoesNotExist()

        rail = false
        compose.onNodeWithTag("review 2701").assertIsDisplayed()
        compose.onNodeWithTag("workspace 2701").assertDoesNotExist()
    }

    @Test
    fun `a file open over the review on the phone shows in the workspace once unfolded`() {
        rail = false
        show()
        shell = review(REVIEW, ShellRoute.ReviewFile(TASK_ID, 1))
        compose.onNodeWithTag("file 2701 1").assertIsDisplayed()

        rail = true
        compose.onNodeWithTag("workspace 2701").assertIsDisplayed()
    }

    @Test
    fun `system back closes the picked review, and leaves the queue alone to go to Now`() {
        show()
        shell = review(REVIEW)
        compose.waitForIdle()
        compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }
        assertEquals(listOf("close review"), actions.calls)

        shell = review()
        compose.waitForIdle()
        compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }
        assertEquals(1, actions.calls.count { call -> call == "close review" })
        assertEquals(2, actions.calls.size)
    }

    @Test
    fun `the workspace runs under the system's bar at the bottom`() {
        show()
        shell = review()
        drawSystemBar()

        assertEquals(
            compose.onRoot().getUnclippedBoundsInRoot().bottom,
            compose.onNodeWithTag("workspace null").getUnclippedBoundsInRoot().bottom
        )
    }

    private fun review(vararg over: ShellRoute) = ShellState(
        selected = Destination.REVIEW,
        stacks = ShellState.ROOTS + (Destination.REVIEW to listOf(ShellRoute.Home(Destination.REVIEW)) + over)
    )

    private companion object {
        const val SYSTEM_BAR_PX = 96

        /** Enough to draw a new pick, and far fewer than an animation between two screens takes. */
        const val FRAMES = 3
        const val LIST = "list"
        const val LAST_LINE = "middle"
        const val TASK_ID = 2701
        const val OTHER = 32
        val TALL = 2000.dp
        val TARGET = ShellRoute.Target(31)
        val GOAL = ShellRoute.Goal(512)
        val REVIEW = ShellRoute.Review(TASK_ID)
        val TASK = ShellRoute.Task(TaskTarget(TASK_ID))
    }
}
