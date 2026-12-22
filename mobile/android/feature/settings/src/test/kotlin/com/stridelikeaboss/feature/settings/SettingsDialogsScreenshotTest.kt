package com.stridelikeaboss.feature.settings

import android.view.View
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
import org.robolectric.shadows.ShadowDialog

/** The question before a sign-out, a time's picker and the time zone list, over Settings. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class SettingsDialogsScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = PHONE)
    fun signOutPhoneLight() = capture(darkTheme = false, state = SIGN_OUT)

    @Test
    @Config(qualifiers = PHONE)
    fun signOutPhoneDark() = capture(darkTheme = true, state = SIGN_OUT)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun signOutPhoneLightLargestText() = capture(darkTheme = false, state = SIGN_OUT, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun signOutPhoneDarkLargestText() = capture(darkTheme = true, state = SIGN_OUT, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun signOutTabletLight() = capture(darkTheme = false, state = SIGN_OUT)

    @Test
    @Config(qualifiers = TABLET)
    fun signOutTabletDark() = capture(darkTheme = true, state = SIGN_OUT)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun signOutTabletLightLargestText() = capture(darkTheme = false, state = SIGN_OUT, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun signOutTabletDarkLargestText() = capture(darkTheme = true, state = SIGN_OUT, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun startsPhoneLight() = capture(darkTheme = false, state = STARTS)

    @Test
    @Config(qualifiers = PHONE)
    fun startsPhoneDark() = capture(darkTheme = true, state = STARTS)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun startsPhoneLightLargestText() = capture(darkTheme = false, state = STARTS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun startsPhoneDarkLargestText() = capture(darkTheme = true, state = STARTS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun startsTabletLight() = capture(darkTheme = false, state = STARTS)

    @Test
    @Config(qualifiers = TABLET)
    fun startsTabletDark() = capture(darkTheme = true, state = STARTS)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun startsTabletLightLargestText() = capture(darkTheme = false, state = STARTS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun startsTabletDarkLargestText() = capture(darkTheme = true, state = STARTS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun zonesPhoneLight() = capture(darkTheme = false, state = ZONES)

    @Test
    @Config(qualifiers = PHONE)
    fun zonesPhoneDark() = capture(darkTheme = true, state = ZONES)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun zonesPhoneLightLargestText() = capture(darkTheme = false, state = ZONES, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun zonesPhoneDarkLargestText() = capture(darkTheme = true, state = ZONES, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun zonesTabletLight() = capture(darkTheme = false, state = ZONES)

    @Test
    @Config(qualifiers = TABLET)
    fun zonesTabletDark() = capture(darkTheme = true, state = ZONES)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun zonesTabletLightLargestText() = capture(darkTheme = false, state = ZONES, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun zonesTabletDarkLargestText() = capture(darkTheme = true, state = ZONES, fontScale = LARGEST)

    @OptIn(ExperimentalRoborazziApi::class)
    private fun capture(darkTheme: Boolean, state: SettingsUiState, fontScale: Float = 1f) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) { SettingsScreen(state, SettingsActions(), CLOCK) }
        }
        clearDialogFocus()
        captureScreenRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    /** Robolectric focuses a dialog's first field, which a phone does not. */
    private fun clearDialogFocus() {
        val content: View = checkNotNull(ShadowDialog.getLatestDialog()?.window).decorView
        compose.runOnIdle { content.clearFocus() }
        compose.waitForIdle()
    }

    private companion object {
        const val PHONE = "w411dp-h914dp-xhdpi"
        const val TABLET = "w1280dp-h800dp-xhdpi"
        const val GERMAN_PHONE = "de-w411dp-h914dp-xhdpi"
        const val GERMAN_TABLET = "de-w1280dp-h800dp-xhdpi"
        const val LARGEST = 2f

        val CLOCK = SettingsClock(is24Hour = true, zone = TimeZone.getTimeZone("Europe/London"))
        val SIGN_OUT = SettingsUiState(
            account = SAM,
            stored = DECISIONS_ONLY,
            fetchedAt = FETCHED,
            dialog = SettingsDialog.SIGN_OUT
        )
        val STARTS = SIGN_OUT.copy(dialog = SettingsDialog.STARTS)
        val ZONES = SIGN_OUT.copy(
            dialog = SettingsDialog.ZONE,
            zones = ZoneResults(
                query = "",
                choices = listOf(
                    ZoneChoice("Europe/Lisbon", "Lisbon", "Portugal Time"),
                    ZoneChoice("Europe/London", "London", "United Kingdom Time"),
                    ZoneChoice("America/New_York", "New York", "Eastern Time"),
                    ZoneChoice("Asia/Tokyo", "Tokyo", "Japan Time")
                )
            )
        )
    }
}
