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
import com.stridelikeaboss.core.data.StallReason
import com.stridelikeaboss.core.data.StalledAgent
import com.stridelikeaboss.core.data.TargetRisk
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
 * The Target screen as the AndroidTarget artboard draws it: at risk with its
 * reasons, archived, with no goal, offline, while it loads, with nothing
 * saved and not found.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class TargetScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = PHONE)
    fun riskPhoneLight() = capture(darkTheme = false, state = RISK)

    @Test
    @Config(qualifiers = PHONE)
    fun riskPhoneDark() = capture(darkTheme = true, state = RISK)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun riskPhoneLightLargestText() = capture(darkTheme = false, state = RISK, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun riskPhoneDarkLargestText() = capture(darkTheme = true, state = RISK, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun riskTabletLight() = capture(darkTheme = false, state = RISK)

    @Test
    @Config(qualifiers = TABLET)
    fun riskTabletDark() = capture(darkTheme = true, state = RISK)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun riskTabletLightLargestText() = capture(darkTheme = false, state = RISK, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun riskTabletDarkLargestText() = capture(darkTheme = true, state = RISK, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun archivedPhoneLight() = capture(darkTheme = false, state = ARCHIVED)

    @Test
    @Config(qualifiers = PHONE)
    fun archivedPhoneDark() = capture(darkTheme = true, state = ARCHIVED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun archivedPhoneLightLargestText() = capture(darkTheme = false, state = ARCHIVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun archivedPhoneDarkLargestText() = capture(darkTheme = true, state = ARCHIVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun archivedTabletLight() = capture(darkTheme = false, state = ARCHIVED)

    @Test
    @Config(qualifiers = TABLET)
    fun archivedTabletDark() = capture(darkTheme = true, state = ARCHIVED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun archivedTabletLightLargestText() = capture(darkTheme = false, state = ARCHIVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun archivedTabletDarkLargestText() = capture(darkTheme = true, state = ARCHIVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun noGoalsPhoneLight() = capture(darkTheme = false, state = NO_GOALS)

    @Test
    @Config(qualifiers = PHONE)
    fun noGoalsPhoneDark() = capture(darkTheme = true, state = NO_GOALS)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun noGoalsPhoneLightLargestText() = capture(darkTheme = false, state = NO_GOALS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun noGoalsPhoneDarkLargestText() = capture(darkTheme = true, state = NO_GOALS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun noGoalsTabletLight() = capture(darkTheme = false, state = NO_GOALS)

    @Test
    @Config(qualifiers = TABLET)
    fun noGoalsTabletDark() = capture(darkTheme = true, state = NO_GOALS)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun noGoalsTabletLightLargestText() = capture(darkTheme = false, state = NO_GOALS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun noGoalsTabletDarkLargestText() = capture(darkTheme = true, state = NO_GOALS, fontScale = LARGEST)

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
    fun notFoundPhoneLight() = capture(darkTheme = false, state = NOT_FOUND)

    @Test
    @Config(qualifiers = PHONE)
    fun notFoundPhoneDark() = capture(darkTheme = true, state = NOT_FOUND)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun notFoundPhoneLightLargestText() = capture(darkTheme = false, state = NOT_FOUND, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun notFoundPhoneDarkLargestText() = capture(darkTheme = true, state = NOT_FOUND, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun notFoundTabletLight() = capture(darkTheme = false, state = NOT_FOUND)

    @Test
    @Config(qualifiers = TABLET)
    fun notFoundTabletDark() = capture(darkTheme = true, state = NOT_FOUND)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun notFoundTabletLightLargestText() = capture(darkTheme = false, state = NOT_FOUND, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun notFoundTabletDarkLargestText() = capture(darkTheme = true, state = NOT_FOUND, fontScale = LARGEST)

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

    @OptIn(ExperimentalRoborazziApi::class)
    private fun capture(darkTheme: Boolean, state: TargetUiState, fontScale: Float = 1f) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) {
                Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface)) {
                    TargetScreen(state = state, actions = TargetActions(), timeZone = UTC)
                }
            }
        }
        compose.waitForIdle()
        captureScreenRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    private companion object {
        // Tall enough for the whole screen, so nothing past the window's edge is left out of the image.
        const val PHONE = "w411dp-h1000dp-xxhdpi"
        const val TABLET = "w1280dp-h900dp-xhdpi"
        const val GERMAN_PHONE = "de-w411dp-h2400dp-xxhdpi"
        const val GERMAN_TABLET = "de-w1280dp-h2000dp-xhdpi"
        const val LARGEST = 2f

        val UTC: TimeZone = TimeZone.getTimeZone("UTC")

        // The board's target, with a second agent that stalls the goal for both reasons.
        val RISK = TargetDetails.state(
            TargetDetails.atRisk.copy(
                risk = TargetRisk(
                    TargetDetails.slip,
                    listOf(
                        TargetDetails.stalledSeats.copy(
                            agents = TargetDetails.stalledSeats.agents +
                                StalledAgent("Codex", listOf(StallReason.STUCK, StallReason.DORMANT))
                        )
                    )
                )
            )
        )

        val ARCHIVED = TargetDetails.state(TargetDetails.archived)
        val NO_GOALS = TargetDetails.state(TargetDetails.empty)

        // The saved copy, shown under the banner while the device is offline.
        val OFFLINE = TargetDetails.state(TargetDetails.atRisk).copy(online = false)
        val LOADING = TargetUiState(targetId = 31)
        val NOT_FOUND = LOADING.copy(gone = true)
        val NOTHING_SAVED = LOADING.copy(online = false, lastLoadFailed = true)
    }
}
