package com.stridelikeaboss.app

import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onRoot
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.captureRoboImage
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.testing.StrideRoborazzi
import com.stridelikeaboss.feature.agents.GoalTitle
import com.stridelikeaboss.feature.boards.TaskTarget
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * The shell as the AndroidMain artboard draws it: Now's first screen with its
 * badge, avatar and New task, and the bar over each kind of pushed screen;
 * and on the tablet, AndroidTabletReview's rail in place of the bar, with the
 * status columns beside it. The screens inside have their own tests.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class AppShellScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = PHONE)
    fun nowLight() = capture(NOW, darkTheme = false)

    @Test
    @Config(qualifiers = PHONE)
    fun nowDark() = capture(NOW, darkTheme = true)

    @Test
    @Config(qualifiers = "de-$PHONE")
    fun nowLightLargestText() = capture(NOW, darkTheme = false, fontScale = LARGEST)

    @Test
    @Config(qualifiers = "de-$PHONE")
    fun nowDarkLargestText() = capture(NOW, darkTheme = true, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun boardLight() = capture(BOARD, darkTheme = false)

    @Test
    @Config(qualifiers = PHONE)
    fun boardDark() = capture(BOARD, darkTheme = true)

    @Test
    @Config(qualifiers = TABLET)
    fun tabletLight() = capture(NOW, darkTheme = false)

    @Test
    @Config(qualifiers = TABLET)
    fun tabletDark() = capture(NOW, darkTheme = true)

    @Test
    @Config(qualifiers = "de-$TABLET")
    fun tabletLightLargestText() = capture(NOW, darkTheme = false, fontScale = LARGEST)

    @Test
    @Config(qualifiers = "de-$TABLET")
    fun tabletDarkLargestText() = capture(NOW, darkTheme = true, fontScale = LARGEST)

    @Test
    @Config(qualifiers = "de-$PHONE")
    fun boardLightLargestText() = capture(BOARD, darkTheme = false, fontScale = LARGEST)

    @Test
    @Config(qualifiers = "de-$PHONE")
    fun boardDarkLargestText() = capture(BOARD, darkTheme = true, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun boardTabletLight() = capture(BOARD, darkTheme = false)

    @Test
    @Config(qualifiers = TABLET)
    fun boardTabletDark() = capture(BOARD, darkTheme = true)

    @Test
    @Config(qualifiers = "de-$TABLET")
    fun boardTabletLightLargestText() = capture(BOARD, darkTheme = false, fontScale = LARGEST)

    @Test
    @Config(qualifiers = "de-$TABLET")
    fun boardTabletDarkLargestText() = capture(BOARD, darkTheme = true, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun agentsLight() = capture(AGENTS, darkTheme = false)

    @Test
    @Config(qualifiers = PHONE)
    fun agentsDark() = capture(AGENTS, darkTheme = true)

    @Test
    @Config(qualifiers = "de-$PHONE")
    fun agentsLightLargestText() = capture(AGENTS, darkTheme = false, fontScale = LARGEST)

    @Test
    @Config(qualifiers = "de-$PHONE")
    fun agentsDarkLargestText() = capture(AGENTS, darkTheme = true, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun agentsTabletLight() = capture(AGENTS, darkTheme = false)

    @Test
    @Config(qualifiers = TABLET)
    fun agentsTabletDark() = capture(AGENTS, darkTheme = true)

    @Test
    @Config(qualifiers = "de-$TABLET")
    fun agentsTabletLightLargestText() = capture(AGENTS, darkTheme = false, fontScale = LARGEST)

    @Test
    @Config(qualifiers = "de-$TABLET")
    fun agentsTabletDarkLargestText() = capture(AGENTS, darkTheme = true, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun targetLight() = capture(TARGET, darkTheme = false)

    @Test
    @Config(qualifiers = PHONE)
    fun targetDark() = capture(TARGET, darkTheme = true)

    @Test
    @Config(qualifiers = "de-$PHONE")
    fun targetLightLargestText() = capture(TARGET, darkTheme = false, fontScale = LARGEST)

    @Test
    @Config(qualifiers = "de-$PHONE")
    fun targetDarkLargestText() = capture(TARGET, darkTheme = true, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun targetTabletLight() = capture(TARGET, darkTheme = false)

    @Test
    @Config(qualifiers = TABLET)
    fun targetTabletDark() = capture(TARGET, darkTheme = true)

    @Test
    @Config(qualifiers = "de-$TABLET")
    fun targetTabletLightLargestText() = capture(TARGET, darkTheme = false, fontScale = LARGEST)

    @Test
    @Config(qualifiers = "de-$TABLET")
    fun targetTabletDarkLargestText() = capture(TARGET, darkTheme = true, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun goalLight() = capture(GOAL, darkTheme = false)

    @Test
    @Config(qualifiers = PHONE)
    fun goalDark() = capture(GOAL, darkTheme = true)

    @Test
    @Config(qualifiers = "de-$PHONE")
    fun goalLightLargestText() = capture(GOAL, darkTheme = false, fontScale = LARGEST)

    @Test
    @Config(qualifiers = "de-$PHONE")
    fun goalDarkLargestText() = capture(GOAL, darkTheme = true, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun goalTabletLight() = capture(GOAL, darkTheme = false)

    @Test
    @Config(qualifiers = TABLET)
    fun goalTabletDark() = capture(GOAL, darkTheme = true)

    @Test
    @Config(qualifiers = "de-$TABLET")
    fun goalTabletLightLargestText() = capture(GOAL, darkTheme = false, fontScale = LARGEST)

    @Test
    @Config(qualifiers = "de-$TABLET")
    fun goalTabletDarkLargestText() = capture(GOAL, darkTheme = true, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun taskLight() = capture(TASK, darkTheme = false)

    @Test
    @Config(qualifiers = PHONE)
    fun taskDark() = capture(TASK, darkTheme = true)

    @Test
    @Config(qualifiers = "de-$PHONE")
    fun taskLightLargestText() = capture(TASK, darkTheme = false, fontScale = LARGEST)

    @Test
    @Config(qualifiers = "de-$PHONE")
    fun taskDarkLargestText() = capture(TASK, darkTheme = true, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun taskTabletLight() = capture(TASK, darkTheme = false)

    @Test
    @Config(qualifiers = TABLET)
    fun taskTabletDark() = capture(TASK, darkTheme = true)

    @Test
    @Config(qualifiers = "de-$TABLET")
    fun taskTabletLightLargestText() = capture(TASK, darkTheme = false, fontScale = LARGEST)

    @Test
    @Config(qualifiers = "de-$TABLET")
    fun taskTabletDarkLargestText() = capture(TASK, darkTheme = true, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun reviewLight() = capture(REVIEW, darkTheme = false)

    @Test
    @Config(qualifiers = PHONE)
    fun reviewDark() = capture(REVIEW, darkTheme = true)

    @Test
    @Config(qualifiers = "de-$PHONE")
    fun reviewLightLargestText() = capture(REVIEW, darkTheme = false, fontScale = LARGEST)

    @Test
    @Config(qualifiers = "de-$PHONE")
    fun reviewDarkLargestText() = capture(REVIEW, darkTheme = true, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun reviewTabletLight() = capture(REVIEW, darkTheme = false)

    @Test
    @Config(qualifiers = TABLET)
    fun reviewTabletDark() = capture(REVIEW, darkTheme = true)

    @Test
    @Config(qualifiers = "de-$TABLET")
    fun reviewTabletLightLargestText() = capture(REVIEW, darkTheme = false, fontScale = LARGEST)

    @Test
    @Config(qualifiers = "de-$TABLET")
    fun reviewTabletDarkLargestText() = capture(REVIEW, darkTheme = true, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun fileLight() = capture(FILE, darkTheme = false)

    @Test
    @Config(qualifiers = PHONE)
    fun fileDark() = capture(FILE, darkTheme = true)

    @Test
    @Config(qualifiers = "de-$PHONE")
    fun fileLightLargestText() = capture(FILE, darkTheme = false, fontScale = LARGEST)

    @Test
    @Config(qualifiers = "de-$PHONE")
    fun fileDarkLargestText() = capture(FILE, darkTheme = true, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun fileTabletLight() = capture(FILE, darkTheme = false)

    @Test
    @Config(qualifiers = TABLET)
    fun fileTabletDark() = capture(FILE, darkTheme = true)

    @Test
    @Config(qualifiers = "de-$TABLET")
    fun fileTabletLightLargestText() = capture(FILE, darkTheme = false, fontScale = LARGEST)

    @Test
    @Config(qualifiers = "de-$TABLET")
    fun fileTabletDarkLargestText() = capture(FILE, darkTheme = true, fontScale = LARGEST)

    private fun show(state: ShellState, darkTheme: Boolean, fontScale: Float) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent { StrideTheme(darkTheme = darkTheme) { AppShell(state, NoShellActions) } }
    }

    private fun capture(state: ShellState, darkTheme: Boolean, fontScale: Float = 1f) {
        show(state, darkTheme, fontScale)
        compose.onRoot().captureRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    private companion object {
        const val PHONE = "w411dp-h914dp-xxhdpi"
        const val TABLET = "w1280dp-h800dp-xhdpi"
        const val LARGEST = 2f
        val NOW = ShellState(waiting = 4, person = "Alex Example")
        val BOARD = ShellState(selected = Destination.BOARDS, waiting = 4)

        // Beside the rail these four draw the status columns: nothing picked, a target, its goal and a task.
        val AGENTS = pushed(Destination.AGENTS)
        val TARGET = pushed(Destination.AGENTS, ShellRoute.Target(31))
        val GOAL = pushed(Destination.AGENTS, ShellRoute.Target(31), ShellRoute.Goal(512))
            .copy(goalTitle = GoalTitle(512, "G512"))
        val TASK = pushed(Destination.AGENTS, ShellRoute.Target(31), ShellRoute.Task(TaskTarget(2701)))

        // Beside the rail both are the workspace's, which draws its own title, so they look the same there.
        val REVIEW = pushed(Destination.REVIEW, ShellRoute.Review(2701))
        val FILE = pushed(Destination.REVIEW, ShellRoute.Review(2701), ShellRoute.ReviewFile(2701, 0))
            .copy(fileName = "member_table.ex")

        private fun pushed(selected: Destination, vararg routes: ShellRoute) = ShellState(
            selected = selected,
            stacks = ShellState.ROOTS + (selected to listOf(ShellRoute.Home(selected)) + routes),
            waiting = 4
        )
    }
}
