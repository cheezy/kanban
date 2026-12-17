package com.stridelikeaboss.feature.agents

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.stridelikeaboss.core.data.AgentRoster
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
 * The Agents tab as the AndroidAgents artboard draws it: the roster with its
 * goals, offline with the saved roster, the sides not built yet, and what
 * stands in for the roster while it loads, when nothing is saved and when empty.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class AgentsScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = PHONE)
    fun rosterPhoneLight() = capture(darkTheme = false, state = ROSTER)

    @Test
    @Config(qualifiers = PHONE)
    fun rosterPhoneDark() = capture(darkTheme = true, state = ROSTER)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun rosterPhoneLightLargestText() = capture(darkTheme = false, state = ROSTER, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun rosterPhoneDarkLargestText() = capture(darkTheme = true, state = ROSTER, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun rosterTabletLight() = capture(darkTheme = false, state = ROSTER)

    @Test
    @Config(qualifiers = TABLET)
    fun rosterTabletDark() = capture(darkTheme = true, state = ROSTER)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun rosterTabletLightLargestText() = capture(darkTheme = false, state = ROSTER, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun rosterTabletDarkLargestText() = capture(darkTheme = true, state = ROSTER, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun offlinePhoneLight() = capture(darkTheme = false, state = OFFLINE)

    @Test
    @Config(qualifiers = PHONE)
    fun offlinePhoneDark() = capture(darkTheme = true, state = OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun offlinePhoneLightLargestText() = capture(darkTheme = false, state = OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun offlinePhoneDarkLargestText() = capture(darkTheme = true, state = OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun offlineTabletLight() = capture(darkTheme = false, state = OFFLINE)

    @Test
    @Config(qualifiers = TABLET)
    fun offlineTabletDark() = capture(darkTheme = true, state = OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun offlineTabletLightLargestText() = capture(darkTheme = false, state = OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun offlineTabletDarkLargestText() = capture(darkTheme = true, state = OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun targetsPhoneLight() = capture(darkTheme = false, state = TARGETS)

    @Test
    @Config(qualifiers = PHONE)
    fun targetsPhoneDark() = capture(darkTheme = true, state = TARGETS)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun targetsPhoneLightLargestText() = capture(darkTheme = false, state = TARGETS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun targetsPhoneDarkLargestText() = capture(darkTheme = true, state = TARGETS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun targetsTabletLight() = capture(darkTheme = false, state = TARGETS)

    @Test
    @Config(qualifiers = TABLET)
    fun targetsTabletDark() = capture(darkTheme = true, state = TARGETS)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun targetsTabletLightLargestText() = capture(darkTheme = false, state = TARGETS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun targetsTabletDarkLargestText() = capture(darkTheme = true, state = TARGETS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun goalsSidePhoneLight() = capture(darkTheme = false, state = GOALS_SIDE)

    @Test
    @Config(qualifiers = PHONE)
    fun goalsSidePhoneDark() = capture(darkTheme = true, state = GOALS_SIDE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun goalsSidePhoneLightLargestText() = capture(darkTheme = false, state = GOALS_SIDE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun goalsSidePhoneDarkLargestText() = capture(darkTheme = true, state = GOALS_SIDE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun goalsSideTabletLight() = capture(darkTheme = false, state = GOALS_SIDE)

    @Test
    @Config(qualifiers = TABLET)
    fun goalsSideTabletDark() = capture(darkTheme = true, state = GOALS_SIDE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun goalsSideTabletLightLargestText() = capture(darkTheme = false, state = GOALS_SIDE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun goalsSideTabletDarkLargestText() = capture(darkTheme = true, state = GOALS_SIDE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun loadingPhoneLight() = capture(darkTheme = false, state = LOADING)

    @Test
    @Config(qualifiers = PHONE)
    fun loadingPhoneDark() = capture(darkTheme = true, state = LOADING)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun loadingPhoneLightLargestText() = capture(darkTheme = false, state = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun loadingPhoneDarkLargestText() = capture(darkTheme = true, state = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun loadingTabletLight() = capture(darkTheme = false, state = LOADING)

    @Test
    @Config(qualifiers = TABLET)
    fun loadingTabletDark() = capture(darkTheme = true, state = LOADING)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun loadingTabletLightLargestText() = capture(darkTheme = false, state = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun loadingTabletDarkLargestText() = capture(darkTheme = true, state = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun nothingSavedPhoneLight() = capture(darkTheme = false, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = PHONE)
    fun nothingSavedPhoneDark() = capture(darkTheme = true, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun nothingSavedPhoneLightLargestText() = capture(darkTheme = false, state = NOTHING_SAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun nothingSavedPhoneDarkLargestText() = capture(darkTheme = true, state = NOTHING_SAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun nothingSavedTabletLight() = capture(darkTheme = false, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = TABLET)
    fun nothingSavedTabletDark() = capture(darkTheme = true, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun nothingSavedTabletLightLargestText() = capture(darkTheme = false, state = NOTHING_SAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun nothingSavedTabletDarkLargestText() = capture(darkTheme = true, state = NOTHING_SAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun emptyPhoneLight() = capture(darkTheme = false, state = EMPTY)

    @Test
    @Config(qualifiers = PHONE)
    fun emptyPhoneDark() = capture(darkTheme = true, state = EMPTY)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun emptyPhoneLightLargestText() = capture(darkTheme = false, state = EMPTY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun emptyPhoneDarkLargestText() = capture(darkTheme = true, state = EMPTY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun emptyTabletLight() = capture(darkTheme = false, state = EMPTY)

    @Test
    @Config(qualifiers = TABLET)
    fun emptyTabletDark() = capture(darkTheme = true, state = EMPTY)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun emptyTabletLightLargestText() = capture(darkTheme = false, state = EMPTY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun emptyTabletDarkLargestText() = capture(darkTheme = true, state = EMPTY, fontScale = LARGEST)

    @OptIn(ExperimentalRoborazziApi::class)
    private fun capture(darkTheme: Boolean, state: AgentsUiState, fontScale: Float = 1f) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) {
                Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface)) {
                    AgentsScreen(state = state, onSelect = {}, onOpenGoal = {}, timeZone = UTC)
                }
            }
        }
        compose.waitForIdle()
        captureScreenRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    private companion object {
        // Tall enough for the whole tab, so nothing past the window's edge is left out of the image.
        const val PHONE = "w411dp-h1000dp-xxhdpi"
        const val TABLET = "w1280dp-h900dp-xhdpi"
        const val GERMAN_PHONE = "de-w411dp-h2000dp-xxhdpi"
        const val GERMAN_TABLET = "de-w1280dp-h1600dp-xhdpi"
        const val LARGEST = 2f

        val UTC: TimeZone = TimeZone.getTimeZone("UTC")

        // A long agent name beside a dormant agent, so 200% shows how the name and its pill wrap.
        val ROSTER = Agents.state(
            roster = Agents.roster.copy(
                agents = Agents.roster.agents + Agents.aider.copy(
                    name = "Release coordination assistant for the mobile apps",
                    ownerId = 14
                )
            )
        )

        // The saved roster, shown under the banner while the device is offline.
        val OFFLINE = Agents.state(online = false)

        val TARGETS = Agents.state(side = AgentsSide.TARGETS)

        val GOALS_SIDE = Agents.state(side = AgentsSide.GOALS)

        val LOADING = AgentsUiState()

        val NOTHING_SAVED = AgentsUiState(online = false)

        val EMPTY = Agents.state(roster = AgentRoster(agents = emptyList(), goals = emptyList()))
    }
}
