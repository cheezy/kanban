package com.stridelikeaboss.feature.agents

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

/**
 * The status columns beside a tablet's rail, and in the narrowest window that
 * has the rail, with a target picked and with none. A phone never shows them.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class StatusListDetailPaneScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = TABLET)
    fun pickedTabletLight() = capture(darkTheme = false, state = PICKED)

    @Test
    @Config(qualifiers = TABLET)
    fun pickedTabletDark() = capture(darkTheme = true, state = PICKED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun pickedTabletLightLargestText() = capture(darkTheme = false, state = PICKED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun pickedTabletDarkLargestText() = capture(darkTheme = true, state = PICKED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = NARROWEST)
    fun pickedNarrowestLight() = capture(darkTheme = false, state = PICKED)

    @Test
    @Config(qualifiers = NARROWEST)
    fun pickedNarrowestDark() = capture(darkTheme = true, state = PICKED)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun pickedNarrowestLightLargestText() = capture(darkTheme = false, state = PICKED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun pickedNarrowestDarkLargestText() = capture(darkTheme = true, state = PICKED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun nothingPickedTabletLight() = capture(darkTheme = false, state = null)

    @Test
    @Config(qualifiers = TABLET)
    fun nothingPickedTabletDark() = capture(darkTheme = true, state = null)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun nothingPickedTabletLightLargestText() = capture(darkTheme = false, state = null, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun nothingPickedTabletDarkLargestText() = capture(darkTheme = true, state = null, fontScale = LARGEST)

    @Test
    @Config(qualifiers = NARROWEST)
    fun nothingPickedNarrowestLight() = capture(darkTheme = false, state = null)

    @Test
    @Config(qualifiers = NARROWEST)
    fun nothingPickedNarrowestDark() = capture(darkTheme = true, state = null)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun nothingPickedNarrowestLightLargestText() = capture(darkTheme = false, state = null, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun nothingPickedNarrowestDarkLargestText() = capture(darkTheme = true, state = null, fontScale = LARGEST)

    @OptIn(ExperimentalRoborazziApi::class)
    private fun capture(darkTheme: Boolean, state: TargetUiState?, fontScale: Float = 1f) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) {
                Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)) {
                    StatusListDetailPane(
                        list = { Board() },
                        detail = state?.let { @Composable { TargetScreen(it, TargetActions(), timeZone = UTC) } },
                        extra = null
                    )
                }
            }
        }
        compose.waitForIdle()
        captureScreenRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    @Composable
    private fun Board() {
        AgentsScreen(
            state = Agents.state(side = AgentsSide.TARGETS),
            targets = LIST,
            goals = Goals.counting(open = 1),
            actions = AgentsActions(),
            timeZone = UTC
        )
    }

    private companion object {
        // The width beside an 88 dp rail, and tall enough for both columns.
        const val TABLET = "w1192dp-h900dp-xhdpi"
        const val GERMAN_TABLET = "de-w1192dp-h2400dp-xhdpi"
        const val NARROWEST = "w512dp-h1400dp-xhdpi"
        const val GERMAN_NARROWEST = "de-w512dp-h4400dp-xhdpi"
        const val LARGEST = 2f

        val UTC: TimeZone = TimeZone.getTimeZone("UTC")
        val PICKED = TargetDetails.state(TargetDetails.atRisk)
        val LIST = TargetsUiState(
            rows = Targets.all.map(TargetRowContent::of),
            fetchedAt = Targets.fetchedAt,
            hasAnswer = true
        )
    }
}
