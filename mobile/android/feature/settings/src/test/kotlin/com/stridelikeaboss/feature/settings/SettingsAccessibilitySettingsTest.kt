package com.stridelikeaboss.feature.settings

import androidx.compose.runtime.Composable
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.testing.BoldText
import com.stridelikeaboss.core.designsystem.testing.brokenWords
import com.stridelikeaboss.core.designsystem.testing.cutTexts
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** Settings with the largest text, the largest display size and Bold text: nothing is cut off or broken mid-word. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class SettingsAccessibilitySettingsTest {
    @get:Rule
    val compose = createComposeRule()

    private val loaded = SettingsUiState(account = SAM, stored = DECISIONS_ONLY, fetchedAt = FETCHED)

    @Test
    @Config(qualifiers = "ja-w411dp-h5000dp-xhdpi")
    fun `in Japanese at the largest text the screen is whole`() {
        show { Settings(loaded) }

        assertWhole()
    }

    @Test
    @Config(qualifiers = "de-$LARGEST_DISPLAY")
    fun `in German at the largest text and display size the screen is whole`() {
        show { Settings(loaded) }

        assertWhole()
    }

    @Test
    @Config(qualifiers = "de-$LARGEST_DISPLAY")
    fun `in German with bold text at the largest text and display size the screen is whole`() {
        show { BoldText { Settings(loaded) } }

        assertWhole()
    }

    @Test
    @Config(qualifiers = "de-w320dp-h480dp-xhdpi")
    fun `the zones' Close stays in the window at the largest text and display size`() {
        val zones = (1..40).map { zone -> ZoneChoice("Zone/$zone", "Stadt $zone", "Mitteleuropäische Zeit") }
        show { Settings(loaded.copy(dialog = SettingsDialog.ZONE, zones = ZoneResults("", zones))) }

        compose.onNodeWithText("Schließen").assertIsDisplayed()
    }

    @Composable
    private fun Settings(state: SettingsUiState) {
        val actions = SettingsActions(
            back = {},
            change = {},
            open = {},
            closeDialog = {},
            closeNotice = {},
            searchZones = { _, _ -> },
            retry = {},
            signOut = {},
            openNotificationSettings = {},
            openDevices = {},
            openPrivacyPolicy = {},
            openDeleteAccount = {}
        )
        SettingsScreen(state, actions, SettingsClock(is24Hour = true, TimeZone.getTimeZone("Europe/London")))
    }

    private fun show(content: @Composable () -> Unit) {
        RuntimeEnvironment.setFontScale(2f)
        compose.setContent { StrideTheme(darkTheme = false) { content() } }
        compose.waitForIdle()
    }

    private fun assertWhole() {
        assertEquals(emptyList<String>(), compose.cutTexts())
        assertEquals(emptyList<String>(), compose.brokenWords())
    }

    private companion object {
        /** The Pixel 7's width at its largest display size, tall enough that the whole screen is composed. */
        const val LARGEST_DISPLAY = "w320dp-h7000dp-xhdpi"
    }
}
