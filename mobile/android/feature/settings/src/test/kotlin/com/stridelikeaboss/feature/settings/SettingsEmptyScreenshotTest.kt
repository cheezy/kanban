package com.stridelikeaboss.feature.settings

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

/** Settings with no notification settings to show, where the person can still sign out. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class SettingsEmptyScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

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
    fun failedPhoneLight() = capture(darkTheme = false, state = FAILED)

    @Test
    @Config(qualifiers = PHONE)
    fun failedPhoneDark() = capture(darkTheme = true, state = FAILED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun failedPhoneLightLargestText() = capture(darkTheme = false, state = FAILED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun failedPhoneDarkLargestText() = capture(darkTheme = true, state = FAILED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun failedTabletLight() = capture(darkTheme = false, state = FAILED)

    @Test
    @Config(qualifiers = TABLET)
    fun failedTabletDark() = capture(darkTheme = true, state = FAILED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun failedTabletLightLargestText() = capture(darkTheme = false, state = FAILED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun failedTabletDarkLargestText() = capture(darkTheme = true, state = FAILED, fontScale = LARGEST)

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
    fun planRequiredPhoneLight() = capture(darkTheme = false, state = PLAN_REQUIRED)

    @Test
    @Config(qualifiers = PHONE)
    fun planRequiredPhoneDark() = capture(darkTheme = true, state = PLAN_REQUIRED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun planRequiredPhoneLightLargestText() = capture(darkTheme = false, state = PLAN_REQUIRED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun planRequiredPhoneDarkLargestText() = capture(darkTheme = true, state = PLAN_REQUIRED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun planRequiredTabletLight() = capture(darkTheme = false, state = PLAN_REQUIRED)

    @Test
    @Config(qualifiers = TABLET)
    fun planRequiredTabletDark() = capture(darkTheme = true, state = PLAN_REQUIRED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun planRequiredTabletLightLargestText() = capture(darkTheme = false, state = PLAN_REQUIRED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun planRequiredTabletDarkLargestText() = capture(darkTheme = true, state = PLAN_REQUIRED, fontScale = LARGEST)

    @OptIn(ExperimentalRoborazziApi::class)
    private fun capture(darkTheme: Boolean, state: SettingsUiState, fontScale: Float = 1f) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) { SettingsScreen(state, SettingsActions(), CLOCK) }
        }
        captureScreenRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    private companion object {
        const val PHONE = "w411dp-h914dp-xhdpi"
        const val TABLET = "w1280dp-h1000dp-xhdpi"

        // Tall enough for the whole list, so nothing past the window's edge is left out of the image.
        const val GERMAN_PHONE = "de-w411dp-h1700dp-xhdpi"
        const val GERMAN_TABLET = "de-w1280dp-h1300dp-xhdpi"
        const val LARGEST = 2f

        val CLOCK = SettingsClock(is24Hour = true, zone = TimeZone.getTimeZone("Europe/London"))
        val LOADING = SettingsUiState(account = SAM)
        val FAILED = LOADING.copy(lastLoadFailed = true)
        val NOTHING_SAVED = FAILED.copy(online = false)
        val PLAN_REQUIRED = LOADING.copy(planRequired = true)
    }
}
