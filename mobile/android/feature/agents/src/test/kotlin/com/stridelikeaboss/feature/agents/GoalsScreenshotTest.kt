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
import com.stridelikeaboss.core.data.GoalsFilter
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
 * The Goals side as the AndroidGoals artboard draws it: the open goals with
 * another page to show or on its way, the saved Done goals offline, and what
 * stands in for the list while it loads, with nothing saved and when no goal
 * matches the filter.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class GoalsScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = PHONE)
    fun listPhoneLight() = capture(darkTheme = false, goals = LIST)

    @Test
    @Config(qualifiers = PHONE)
    fun listPhoneDark() = capture(darkTheme = true, goals = LIST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun listPhoneLightLargestText() = capture(darkTheme = false, goals = LIST, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun listPhoneDarkLargestText() = capture(darkTheme = true, goals = LIST, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun listTabletLight() = capture(darkTheme = false, goals = LIST)

    @Test
    @Config(qualifiers = TABLET)
    fun listTabletDark() = capture(darkTheme = true, goals = LIST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun listTabletLightLargestText() = capture(darkTheme = false, goals = LIST, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun listTabletDarkLargestText() = capture(darkTheme = true, goals = LIST, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun offlinePhoneLight() = capture(darkTheme = false, goals = OFFLINE)

    @Test
    @Config(qualifiers = PHONE)
    fun offlinePhoneDark() = capture(darkTheme = true, goals = OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun offlinePhoneLightLargestText() = capture(darkTheme = false, goals = OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun offlinePhoneDarkLargestText() = capture(darkTheme = true, goals = OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun offlineTabletLight() = capture(darkTheme = false, goals = OFFLINE)

    @Test
    @Config(qualifiers = TABLET)
    fun offlineTabletDark() = capture(darkTheme = true, goals = OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun offlineTabletLightLargestText() = capture(darkTheme = false, goals = OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun offlineTabletDarkLargestText() = capture(darkTheme = true, goals = OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun loadingPhoneLight() = capture(darkTheme = false, goals = LOADING)

    @Test
    @Config(qualifiers = PHONE)
    fun loadingPhoneDark() = capture(darkTheme = true, goals = LOADING)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun loadingPhoneLightLargestText() = capture(darkTheme = false, goals = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun loadingPhoneDarkLargestText() = capture(darkTheme = true, goals = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun loadingTabletLight() = capture(darkTheme = false, goals = LOADING)

    @Test
    @Config(qualifiers = TABLET)
    fun loadingTabletDark() = capture(darkTheme = true, goals = LOADING)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun loadingTabletLightLargestText() = capture(darkTheme = false, goals = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun loadingTabletDarkLargestText() = capture(darkTheme = true, goals = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun emptyPhoneLight() = capture(darkTheme = false, goals = EMPTY)

    @Test
    @Config(qualifiers = PHONE)
    fun emptyPhoneDark() = capture(darkTheme = true, goals = EMPTY)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun emptyPhoneLightLargestText() = capture(darkTheme = false, goals = EMPTY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun emptyPhoneDarkLargestText() = capture(darkTheme = true, goals = EMPTY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun emptyTabletLight() = capture(darkTheme = false, goals = EMPTY)

    @Test
    @Config(qualifiers = TABLET)
    fun emptyTabletDark() = capture(darkTheme = true, goals = EMPTY)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun emptyTabletLightLargestText() = capture(darkTheme = false, goals = EMPTY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun emptyTabletDarkLargestText() = capture(darkTheme = true, goals = EMPTY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun nothingSavedPhoneLight() = capture(darkTheme = false, goals = NOTHING_SAVED)

    @Test
    @Config(qualifiers = PHONE)
    fun nothingSavedPhoneDark() = capture(darkTheme = true, goals = NOTHING_SAVED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun nothingSavedPhoneLightLargestText() = capture(darkTheme = false, goals = NOTHING_SAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun nothingSavedPhoneDarkLargestText() = capture(darkTheme = true, goals = NOTHING_SAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun nothingSavedTabletLight() = capture(darkTheme = false, goals = NOTHING_SAVED)

    @Test
    @Config(qualifiers = TABLET)
    fun nothingSavedTabletDark() = capture(darkTheme = true, goals = NOTHING_SAVED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun nothingSavedTabletLightLargestText() = capture(darkTheme = false, goals = NOTHING_SAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun nothingSavedTabletDarkLargestText() = capture(darkTheme = true, goals = NOTHING_SAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun loadingMorePhoneLight() = capture(darkTheme = false, goals = LOADING_MORE)

    @Test
    @Config(qualifiers = PHONE)
    fun loadingMorePhoneDark() = capture(darkTheme = true, goals = LOADING_MORE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun loadingMorePhoneLightLargestText() = capture(darkTheme = false, goals = LOADING_MORE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun loadingMorePhoneDarkLargestText() = capture(darkTheme = true, goals = LOADING_MORE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun loadingMoreTabletLight() = capture(darkTheme = false, goals = LOADING_MORE)

    @Test
    @Config(qualifiers = TABLET)
    fun loadingMoreTabletDark() = capture(darkTheme = true, goals = LOADING_MORE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun loadingMoreTabletLightLargestText() = capture(darkTheme = false, goals = LOADING_MORE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun loadingMoreTabletDarkLargestText() = capture(darkTheme = true, goals = LOADING_MORE, fontScale = LARGEST)

    @OptIn(ExperimentalRoborazziApi::class)
    private fun capture(darkTheme: Boolean, goals: GoalsUiState, fontScale: Float = 1f) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) {
                Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface)) {
                    AgentsScreen(
                        state = SIDE,
                        targets = TargetsUiState(),
                        goals = goals,
                        actions = AgentsActions(),
                        timeZone = UTC
                    )
                }
            }
        }
        compose.waitForIdle()
        captureScreenRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    private companion object {
        // Tall enough for the whole side, so nothing past the window's edge is left out of the image.
        const val PHONE = "w411dp-h1000dp-xxhdpi"
        const val TABLET = "w1280dp-h900dp-xhdpi"
        const val GERMAN_PHONE = "de-w411dp-h2400dp-xxhdpi"
        const val GERMAN_TABLET = "de-w1280dp-h2000dp-xhdpi"
        const val LARGEST = 2f

        val UTC: TimeZone = TimeZone.getTimeZone("UTC")

        val SIDE = Agents.state(side = AgentsSide.GOALS)

        // A long name in a long target, so 200% shows how a title and the board's line wrap.
        val LIST = Goals.state(
            goals = Goals.open + Goals.seats.copy(
                id = 455,
                identifier = "G455",
                title = "Accessibility review of every mobile screen",
                target = "Accessibility conformance for the mobile apps"
            ),
            nextPage = 2
        )

        // The next page on its way: Show more waits for it.
        val LOADING_MORE = LIST.copy(lists = LIST.lists + (LIST.filter to LIST.list.copy(loadingMore = true)))

        // The saved Done goals, shown under the banner while the device is offline.
        val OFFLINE = Goals.state(
            goals = listOf(Goals.invites, Goals.invites.copy(id = 431, identifier = "G431", target = null)),
            filter = GoalsFilter.DONE
        ).copy(online = false)

        val LOADING = GoalsUiState()
        val NOTHING_SAVED = GoalsUiState(online = false)

        val EMPTY = Goals.state(goals = emptyList(), filter = GoalsFilter.NO_TARGET)
    }
}
