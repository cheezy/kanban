package com.stridelikeaboss.feature.boards

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.testing.StrideRoborazzi
import java.util.TimeZone
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** A board's Backlog with a pick, and a task, on a foldable's two displays, the inner one beside the rail. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class BoardsFoldableScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun boardOuterLight() = capture(darkTheme = false, state = BOARD)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun boardOuterDark() = capture(darkTheme = true, state = BOARD)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun boardInnerLight() = capture(darkTheme = false, state = BOARD)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun boardInnerDark() = capture(darkTheme = true, state = BOARD)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun boardOuterLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = BOARD)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun boardOuterDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = BOARD)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET)
    fun boardInnerLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = BOARD)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET)
    fun boardInnerDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = BOARD)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun taskOuterLight() = capture(darkTheme = false, state = TASK)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun taskOuterDark() = capture(darkTheme = true, state = TASK)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun taskInnerLight() = capture(darkTheme = false, state = TASK)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun taskInnerDark() = capture(darkTheme = true, state = TASK)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun taskOuterLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = TASK)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun taskOuterDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = TASK)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET)
    fun taskInnerLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = TASK)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET)
    fun taskInnerDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = TASK)

    @OptIn(ExperimentalRoborazziApi::class)
    private fun capture(darkTheme: Boolean, fontScale: Float = 1f, state: @Composable () -> Unit) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) {
                Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface)) { state() }
            }
        }
        compose.waitForIdle()
        captureScreenRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    private companion object {
        // The Pixel Fold's displays, the inner one less the 88 dp rail; at 200% tall enough for the whole screen.
        const val OUTER_PHONE = "w411dp-h797dp-420dpi"
        const val INNER_TABLET = "w753dp-h701dp-420dpi"
        const val GERMAN_OUTER_PHONE = "de-w411dp-h2000dp-420dpi"
        const val GERMAN_INNER_TABLET = "de-w753dp-h1700dp-420dpi"
        const val LARGEST = 2f

        val UTC: TimeZone = TimeZone.getTimeZone("UTC")
        val BACKLOG = Boards.page(
            cards = listOf(Boards.export, Boards.captured) + Boards.cards(2, from = 2702),
            total = 140,
            nextPage = 2
        )

        val BOARD: @Composable () -> Unit = {
            val state = Boards.state(page = BACKLOG, picked = setOf(Boards.export.id))
            BoardsScreen(state = state, actions = BoardsActions(), timeZone = UTC)
        }
        val TASK: @Composable () -> Unit = {
            TaskDetailScreen(state = Tasks.state(), onOpenOnWeb = {}, onDidScroll = {}, timeZone = UTC)
        }
    }
}
