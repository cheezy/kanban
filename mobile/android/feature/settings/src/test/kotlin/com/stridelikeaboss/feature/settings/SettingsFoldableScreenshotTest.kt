package com.stridelikeaboss.feature.settings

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
import com.stridelikeaboss.core.designsystem.testing.clearSheetFocus
import com.stridelikeaboss.feature.settings.notify.NotifyPromptActions
import com.stridelikeaboss.feature.settings.notify.NotifyPromptScreen
import com.stridelikeaboss.feature.settings.notify.NotifyPromptUiState
import java.util.TimeZone
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** Settings, its dialogs and Turn on notifications on a foldable's two displays, which they fill. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class SettingsFoldableScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun settingsOuterLight() = capture(darkTheme = false, state = SETTINGS)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun settingsOuterDark() = capture(darkTheme = true, state = SETTINGS)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun settingsInnerLight() = capture(darkTheme = false, state = SETTINGS)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun settingsInnerDark() = capture(darkTheme = true, state = SETTINGS)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun settingsOuterLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = SETTINGS)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun settingsOuterDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = SETTINGS)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET)
    fun settingsInnerLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = SETTINGS)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET)
    fun settingsInnerDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = SETTINGS)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun timeOuterLight() = capture(darkTheme = false, state = TIME)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun timeOuterDark() = capture(darkTheme = true, state = TIME)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun timeInnerLight() = capture(darkTheme = false, state = TIME)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun timeInnerDark() = capture(darkTheme = true, state = TIME)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE_DIALOG)
    fun timeOuterLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = TIME)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE_DIALOG)
    fun timeOuterDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = TIME)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET_DIALOG)
    fun timeInnerLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = TIME)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET_DIALOG)
    fun timeInnerDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = TIME)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun zonesOuterLight() = capture(darkTheme = false, state = ZONES)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun zonesOuterDark() = capture(darkTheme = true, state = ZONES)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun zonesInnerLight() = capture(darkTheme = false, state = ZONES)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun zonesInnerDark() = capture(darkTheme = true, state = ZONES)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE_DIALOG)
    fun zonesOuterLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = ZONES)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE_DIALOG)
    fun zonesOuterDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = ZONES)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET_DIALOG)
    fun zonesInnerLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = ZONES)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET_DIALOG)
    fun zonesInnerDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = ZONES)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun signOutOuterLight() = capture(darkTheme = false, state = SIGN_OUT)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun signOutOuterDark() = capture(darkTheme = true, state = SIGN_OUT)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun signOutInnerLight() = capture(darkTheme = false, state = SIGN_OUT)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun signOutInnerDark() = capture(darkTheme = true, state = SIGN_OUT)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE_DIALOG)
    fun signOutOuterLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = SIGN_OUT)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE_DIALOG)
    fun signOutOuterDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = SIGN_OUT)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET_DIALOG)
    fun signOutInnerLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = SIGN_OUT)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET_DIALOG)
    fun signOutInnerDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = SIGN_OUT)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun notifyOuterLight() = capture(darkTheme = false, state = NOTIFY)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun notifyOuterDark() = capture(darkTheme = true, state = NOTIFY)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun notifyInnerLight() = capture(darkTheme = false, state = NOTIFY)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun notifyInnerDark() = capture(darkTheme = true, state = NOTIFY)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE_PROMPT)
    fun notifyOuterLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = NOTIFY)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE_PROMPT)
    fun notifyOuterDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = NOTIFY)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET_PROMPT)
    fun notifyInnerLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = NOTIFY)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET_PROMPT)
    fun notifyInnerDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = NOTIFY)

    @OptIn(ExperimentalRoborazziApi::class)
    private fun capture(darkTheme: Boolean, fontScale: Float = 1f, state: @Composable () -> Unit) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) {
                Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface)) { state() }
            }
        }
        compose.waitForIdle()
        compose.clearSheetFocus()
        captureScreenRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    private companion object {
        // The Pixel Fold's displays; at 200% tall enough for the whole list or prompt.
        const val OUTER_PHONE = "w411dp-h797dp-420dpi"
        const val INNER_TABLET = "w841dp-h701dp-420dpi"
        const val GERMAN_OUTER_PHONE = "de-w411dp-h4300dp-420dpi"
        const val GERMAN_INNER_TABLET = "de-w841dp-h3700dp-420dpi"
        const val GERMAN_OUTER_PHONE_PROMPT = "de-w411dp-h2300dp-420dpi"
        const val GERMAN_INNER_TABLET_PROMPT = "de-w841dp-h1700dp-420dpi"

        // A dialog lies in the middle of its window, so it is shot at the display's own height.
        const val GERMAN_OUTER_PHONE_DIALOG = "de-w411dp-h797dp-420dpi"
        const val GERMAN_INNER_TABLET_DIALOG = "de-w841dp-h701dp-420dpi"
        const val LARGEST = 2f

        val STATE = SettingsUiState(account = SAM, stored = DECISIONS_ONLY, fetchedAt = FETCHED)
        val SETTINGS: @Composable () -> Unit = { Settings(STATE) }
        val TIME: @Composable () -> Unit = { Settings(STATE.copy(dialog = SettingsDialog.STARTS)) }
        val ZONES: @Composable () -> Unit = {
            val choices = listOf(
                ZoneChoice("Europe/Lisbon", "Lisbon", "Portugal Time"),
                ZoneChoice("Europe/London", "London", "United Kingdom Time"),
                ZoneChoice("America/New_York", "New York", "Eastern Time"),
                ZoneChoice("Asia/Tokyo", "Tokyo", "Japan Time")
            )
            Settings(STATE.copy(dialog = SettingsDialog.ZONE, zones = ZoneResults(query = "", choices = choices)))
        }
        val SIGN_OUT: @Composable () -> Unit = { Settings(STATE.copy(dialog = SettingsDialog.SIGN_OUT)) }
        val NOTIFY: @Composable () -> Unit = {
            NotifyPromptScreen(
                NotifyPromptUiState(deviceZone = "Europe/London"),
                NotifyPromptActions({}, {}, {}, {}, {})
            )
        }

        @Composable
        fun Settings(state: SettingsUiState) {
            val clock = SettingsClock(is24Hour = true, zone = TimeZone.getTimeZone("Europe/London"))
            SettingsScreen(state, SettingsActions(), clock)
        }
    }
}
