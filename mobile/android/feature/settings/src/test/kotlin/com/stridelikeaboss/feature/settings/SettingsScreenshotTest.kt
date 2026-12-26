package com.stridelikeaboss.feature.settings

import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.testing.StrideRoborazzi
import java.util.TimeZone
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** Settings as AndroidSettings draws it, with a refused change, and with nothing that can be changed. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class SettingsScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = PHONE)
    fun decisionsPhoneLight() = capture(darkTheme = false, state = DECISIONS)

    @Test
    @Config(qualifiers = PHONE)
    fun decisionsPhoneDark() = capture(darkTheme = true, state = DECISIONS)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun decisionsPhoneLightLargestText() = capture(darkTheme = false, state = DECISIONS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun decisionsPhoneDarkLargestText() = capture(darkTheme = true, state = DECISIONS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun decisionsTabletLight() = capture(darkTheme = false, state = DECISIONS)

    @Test
    @Config(qualifiers = TABLET)
    fun decisionsTabletDark() = capture(darkTheme = true, state = DECISIONS)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun decisionsTabletLightLargestText() = capture(darkTheme = false, state = DECISIONS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun decisionsTabletDarkLargestText() = capture(darkTheme = true, state = DECISIONS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun refusedPhoneLight() = capture(darkTheme = false, state = REFUSED)

    @Test
    @Config(qualifiers = PHONE)
    fun refusedPhoneDark() = capture(darkTheme = true, state = REFUSED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun refusedPhoneLightLargestText() = capture(darkTheme = false, state = REFUSED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun refusedPhoneDarkLargestText() = capture(darkTheme = true, state = REFUSED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun refusedTabletLight() = capture(darkTheme = false, state = REFUSED)

    @Test
    @Config(qualifiers = TABLET)
    fun refusedTabletDark() = capture(darkTheme = true, state = REFUSED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun refusedTabletLightLargestText() = capture(darkTheme = false, state = REFUSED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun refusedTabletDarkLargestText() = capture(darkTheme = true, state = REFUSED, fontScale = LARGEST)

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
    fun savedCopyPhoneLight() = capture(darkTheme = false, state = SAVED_COPY)

    @Test
    @Config(qualifiers = PHONE)
    fun savedCopyPhoneDark() = capture(darkTheme = true, state = SAVED_COPY)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun savedCopyPhoneLightLargestText() = capture(darkTheme = false, state = SAVED_COPY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun savedCopyPhoneDarkLargestText() = capture(darkTheme = true, state = SAVED_COPY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun savedCopyTabletLight() = capture(darkTheme = false, state = SAVED_COPY)

    @Test
    @Config(qualifiers = TABLET)
    fun savedCopyTabletDark() = capture(darkTheme = true, state = SAVED_COPY)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun savedCopyTabletLightLargestText() = capture(darkTheme = false, state = SAVED_COPY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun savedCopyTabletDarkLargestText() = capture(darkTheme = true, state = SAVED_COPY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun signingOutPhoneLight() = capture(darkTheme = false, state = SIGNING_OUT)

    @Test
    @Config(qualifiers = PHONE)
    fun signingOutPhoneDark() = capture(darkTheme = true, state = SIGNING_OUT)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun signingOutPhoneLightLargestText() = capture(darkTheme = false, state = SIGNING_OUT, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun signingOutPhoneDarkLargestText() = capture(darkTheme = true, state = SIGNING_OUT, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun signingOutTabletLight() = capture(darkTheme = false, state = SIGNING_OUT)

    @Test
    @Config(qualifiers = TABLET)
    fun signingOutTabletDark() = capture(darkTheme = true, state = SIGNING_OUT)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun signingOutTabletLightLargestText() = capture(darkTheme = false, state = SIGNING_OUT, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun signingOutTabletDarkLargestText() = capture(darkTheme = true, state = SIGNING_OUT, fontScale = LARGEST)

    @OptIn(ExperimentalRoborazziApi::class)
    private fun capture(darkTheme: Boolean, state: SettingsUiState, fontScale: Float = 1f) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) { SettingsScreen(state, SettingsActions(), CLOCK) }
        }
        captureScreenRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    private companion object {
        // Tall enough for the whole list, so nothing past the window's edge is left out of the image.
        const val PHONE = "w411dp-h1900dp-xhdpi"
        const val TABLET = "w1280dp-h1800dp-xhdpi"
        const val GERMAN_PHONE = "de-w411dp-h4600dp-xhdpi"
        const val GERMAN_TABLET = "de-w1280dp-h3800dp-xhdpi"
        const val LARGEST = 2f

        val CLOCK = SettingsClock(is24Hour = true, zone = TimeZone.getTimeZone("Europe/London"))
        val DECISIONS = SettingsUiState(account = SAM, stored = DECISIONS_ONLY, fetchedAt = FETCHED)
        val REFUSED = DECISIONS.copy(
            stored = NEITHER_MODE,
            notice = SettingsNotice(DesignR.string.settings_quiet_same_time, SettingsField.ENDS)
        )
        val OFFLINE = DECISIONS.copy(online = false)
        val SAVED_COPY = DECISIONS.copy(
            stored = NEITHER_MODE.copy(quietHoursEnabled = false),
            lastLoadFailed = true
        )
        val SIGNING_OUT = DECISIONS.copy(signingOut = true)
    }
}
