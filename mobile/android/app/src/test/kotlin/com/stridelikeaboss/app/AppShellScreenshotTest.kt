package com.stridelikeaboss.app

import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onRoot
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.captureRoboImage
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.testing.StrideRoborazzi
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * The shell as the AndroidMain, AndroidSettings and AndroidCapture artboards
 * draw it: Now's first screen with its badge, avatar and New task, a pushed
 * route, Settings and the New task sheet, in both themes; Now at 200% font
 * scale in German, whose labels run longest; and the tablet, where the shell
 * draws AndroidTabletReview's rail in place of the bar.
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
    @Config(qualifiers = PHONE)
    fun settingsLight() = capture(SETTINGS, darkTheme = false)

    @Test
    @Config(qualifiers = PHONE)
    fun settingsDark() = capture(SETTINGS, darkTheme = true)

    @Test
    @Config(qualifiers = PHONE)
    fun newTaskSheetLight() = captureScreen(SHEET, darkTheme = false)

    @Test
    @Config(qualifiers = PHONE)
    fun newTaskSheetDark() = captureScreen(SHEET, darkTheme = true)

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

    private fun show(state: ShellState, darkTheme: Boolean, fontScale: Float) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent { StrideTheme(darkTheme = darkTheme) { AppShell(state, NoShellActions) } }
    }

    private fun capture(state: ShellState, darkTheme: Boolean, fontScale: Float = 1f) {
        show(state, darkTheme, fontScale)
        compose.onRoot().captureRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    /** The sheet is a window of its own, so the image takes the whole screen. */
    @OptIn(ExperimentalRoborazziApi::class)
    private fun captureScreen(state: ShellState, darkTheme: Boolean) {
        show(state, darkTheme, fontScale = 1f)
        compose.waitForIdle()
        captureScreenRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    private companion object {
        const val PHONE = "w411dp-h914dp-xxhdpi"
        const val TABLET = "w1280dp-h800dp-xhdpi"
        const val LARGEST = 2f
        val NOW = ShellState(waiting = 4, person = "Alex Example")
        val BOARD = ShellState(
            selected = Destination.BOARDS,
            stacks = ShellState.ROOTS + (
                Destination.BOARDS to
                    listOf(ShellRoute.Home(Destination.BOARDS), ShellRoute.Board(7L, BoardColumn.BACKLOG))
                ),
            waiting = 4
        )
        val SETTINGS = NOW.copy(settingsOpen = true)
        val SHEET = NOW.copy(sheet = ShellSheet.NEW_TASK)
    }
}
