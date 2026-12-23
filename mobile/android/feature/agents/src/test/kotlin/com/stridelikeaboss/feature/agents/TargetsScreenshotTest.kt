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
 * The Targets side as the AndroidTargets artboard draws it: the list with its
 * status tiles, the saved list offline, and what stands in for the list while
 * it loads, with nothing saved and when the person has no target.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class TargetsScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = PHONE)
    fun listPhoneLight() = capture(darkTheme = false, targets = LIST)

    @Test
    @Config(qualifiers = PHONE)
    fun listPhoneDark() = capture(darkTheme = true, targets = LIST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun listPhoneLightLargestText() = capture(darkTheme = false, targets = LIST, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun listPhoneDarkLargestText() = capture(darkTheme = true, targets = LIST, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun listTabletLight() = capture(darkTheme = false, targets = LIST)

    @Test
    @Config(qualifiers = TABLET)
    fun listTabletDark() = capture(darkTheme = true, targets = LIST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun listTabletLightLargestText() = capture(darkTheme = false, targets = LIST, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun listTabletDarkLargestText() = capture(darkTheme = true, targets = LIST, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun offlinePhoneLight() = capture(darkTheme = false, targets = OFFLINE)

    @Test
    @Config(qualifiers = PHONE)
    fun offlinePhoneDark() = capture(darkTheme = true, targets = OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun offlinePhoneLightLargestText() = capture(darkTheme = false, targets = OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun offlinePhoneDarkLargestText() = capture(darkTheme = true, targets = OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun offlineTabletLight() = capture(darkTheme = false, targets = OFFLINE)

    @Test
    @Config(qualifiers = TABLET)
    fun offlineTabletDark() = capture(darkTheme = true, targets = OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun offlineTabletLightLargestText() = capture(darkTheme = false, targets = OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun offlineTabletDarkLargestText() = capture(darkTheme = true, targets = OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun loadingPhoneLight() = capture(darkTheme = false, targets = LOADING)

    @Test
    @Config(qualifiers = PHONE)
    fun loadingPhoneDark() = capture(darkTheme = true, targets = LOADING)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun loadingPhoneLightLargestText() = capture(darkTheme = false, targets = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun loadingPhoneDarkLargestText() = capture(darkTheme = true, targets = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun loadingTabletLight() = capture(darkTheme = false, targets = LOADING)

    @Test
    @Config(qualifiers = TABLET)
    fun loadingTabletDark() = capture(darkTheme = true, targets = LOADING)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun loadingTabletLightLargestText() = capture(darkTheme = false, targets = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun loadingTabletDarkLargestText() = capture(darkTheme = true, targets = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun emptyPhoneLight() = capture(darkTheme = false, targets = EMPTY)

    @Test
    @Config(qualifiers = PHONE)
    fun emptyPhoneDark() = capture(darkTheme = true, targets = EMPTY)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun emptyPhoneLightLargestText() = capture(darkTheme = false, targets = EMPTY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun emptyPhoneDarkLargestText() = capture(darkTheme = true, targets = EMPTY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun emptyTabletLight() = capture(darkTheme = false, targets = EMPTY)

    @Test
    @Config(qualifiers = TABLET)
    fun emptyTabletDark() = capture(darkTheme = true, targets = EMPTY)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun emptyTabletLightLargestText() = capture(darkTheme = false, targets = EMPTY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun emptyTabletDarkLargestText() = capture(darkTheme = true, targets = EMPTY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun nothingSavedPhoneLight() = capture(darkTheme = false, targets = NOTHING_SAVED)

    @Test
    @Config(qualifiers = PHONE)
    fun nothingSavedPhoneDark() = capture(darkTheme = true, targets = NOTHING_SAVED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun nothingSavedPhoneLightLargestText() = capture(darkTheme = false, targets = NOTHING_SAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun nothingSavedPhoneDarkLargestText() = capture(darkTheme = true, targets = NOTHING_SAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun nothingSavedTabletLight() = capture(darkTheme = false, targets = NOTHING_SAVED)

    @Test
    @Config(qualifiers = TABLET)
    fun nothingSavedTabletDark() = capture(darkTheme = true, targets = NOTHING_SAVED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun nothingSavedTabletLightLargestText() = capture(darkTheme = false, targets = NOTHING_SAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun nothingSavedTabletDarkLargestText() = capture(darkTheme = true, targets = NOTHING_SAVED, fontScale = LARGEST)

    @OptIn(ExperimentalRoborazziApi::class)
    private fun capture(darkTheme: Boolean, targets: TargetsUiState, fontScale: Float = 1f) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) {
                Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface)) {
                    AgentsScreen(
                        state = SIDE,
                        targets = targets,
                        goals = Goals.counting(SIDE.goals.size),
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

        val SIDE = Agents.state(side = AgentsSide.TARGETS)

        // A long name on an archived target, so 200% shows how a name and its pills wrap.
        val LIST = TargetsUiState(
            rows = (
                Targets.all + Targets.docs.copy(id = 36, name = "Accessibility review of every mobile screen")
                ).map(TargetRowContent::of),
            fetchedAt = Targets.fetchedAt,
            hasAnswer = true
        )

        // The saved list, shown under the banner while the device is offline.
        val OFFLINE = LIST.copy(online = false)

        val LOADING = TargetsUiState()
        val NOTHING_SAVED = TargetsUiState(online = false)

        val EMPTY = TargetsUiState(fetchedAt = Targets.fetchedAt, hasAnswer = true)
    }
}
