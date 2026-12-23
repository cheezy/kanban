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
 * The Goal screen as the AndroidGoal artboard draws it: the board's goal, one
 * with no task, offline, while it loads, with nothing saved and gone.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class GoalScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = PHONE)
    fun goalPhoneLight() = capture(darkTheme = false, state = GOAL)

    @Test
    @Config(qualifiers = PHONE)
    fun goalPhoneDark() = capture(darkTheme = true, state = GOAL)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun goalPhoneLightLargestText() = capture(darkTheme = false, state = GOAL, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun goalPhoneDarkLargestText() = capture(darkTheme = true, state = GOAL, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun goalTabletLight() = capture(darkTheme = false, state = GOAL)

    @Test
    @Config(qualifiers = TABLET)
    fun goalTabletDark() = capture(darkTheme = true, state = GOAL)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun goalTabletLightLargestText() = capture(darkTheme = false, state = GOAL, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun goalTabletDarkLargestText() = capture(darkTheme = true, state = GOAL, fontScale = LARGEST)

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
    fun gonePhoneLight() = capture(darkTheme = false, state = GONE)

    @Test
    @Config(qualifiers = PHONE)
    fun gonePhoneDark() = capture(darkTheme = true, state = GONE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun gonePhoneLightLargestText() = capture(darkTheme = false, state = GONE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun gonePhoneDarkLargestText() = capture(darkTheme = true, state = GONE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun goneTabletLight() = capture(darkTheme = false, state = GONE)

    @Test
    @Config(qualifiers = TABLET)
    fun goneTabletDark() = capture(darkTheme = true, state = GONE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun goneTabletLightLargestText() = capture(darkTheme = false, state = GONE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun goneTabletDarkLargestText() = capture(darkTheme = true, state = GONE, fontScale = LARGEST)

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
    private fun capture(darkTheme: Boolean, state: GoalUiState, fontScale: Float = 1f) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) {
                Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface)) {
                    GoalScreen(state = state, actions = GoalActions(), timeZone = UTC)
                }
            }
        }
        compose.waitForIdle()
        captureScreenRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    private companion object {
        // Tall enough for the whole screen, so nothing past the window's edge is left out of the image.
        const val PHONE = "w411dp-h1100dp-xxhdpi"
        const val TABLET = "w1280dp-h1000dp-xhdpi"
        const val GERMAN_PHONE = "de-w411dp-h2400dp-xxhdpi"
        const val GERMAN_TABLET = "de-w1280dp-h1900dp-xhdpi"
        const val LARGEST = 2f

        val UTC: TimeZone = TimeZone.getTimeZone("UTC")

        val GOAL = GoalDetails.state(GoalDetails.seats)
        val EMPTY = GoalDetails.state(GoalDetails.empty)

        // The saved copy, shown under the banner while the device is offline.
        val OFFLINE = GOAL.copy(online = false)
        val LOADING = GoalUiState(goalId = 512)
        val GONE = LOADING.copy(gone = true)
        val NOTHING_SAVED = LOADING.copy(online = false, lastLoadFailed = true)
    }
}
