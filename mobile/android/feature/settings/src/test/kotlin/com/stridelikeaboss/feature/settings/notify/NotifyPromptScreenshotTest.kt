package com.stridelikeaboss.feature.settings.notify

import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.stridelikeaboss.core.data.NotifyMode
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.testing.StrideRoborazzi
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** Turn on notifications as AndroidNotify draws it, with the other choices, after a failed save and while it saves. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class NotifyPromptScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = PHONE)
    fun askPhoneLight() = capture(darkTheme = false, state = ASK)

    @Test
    @Config(qualifiers = PHONE)
    fun askPhoneDark() = capture(darkTheme = true, state = ASK)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun askPhoneLightLargestText() = capture(darkTheme = false, state = ASK, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun askPhoneDarkLargestText() = capture(darkTheme = true, state = ASK, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun askTabletLight() = capture(darkTheme = false, state = ASK)

    @Test
    @Config(qualifiers = TABLET)
    fun askTabletDark() = capture(darkTheme = true, state = ASK)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun askTabletLightLargestText() = capture(darkTheme = false, state = ASK, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun askTabletDarkLargestText() = capture(darkTheme = true, state = ASK, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun everyPhoneLight() = capture(darkTheme = false, state = EVERY)

    @Test
    @Config(qualifiers = PHONE)
    fun everyPhoneDark() = capture(darkTheme = true, state = EVERY)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun everyPhoneLightLargestText() = capture(darkTheme = false, state = EVERY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun everyPhoneDarkLargestText() = capture(darkTheme = true, state = EVERY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun everyTabletLight() = capture(darkTheme = false, state = EVERY)

    @Test
    @Config(qualifiers = TABLET)
    fun everyTabletDark() = capture(darkTheme = true, state = EVERY)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun everyTabletLightLargestText() = capture(darkTheme = false, state = EVERY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun everyTabletDarkLargestText() = capture(darkTheme = true, state = EVERY, fontScale = LARGEST)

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
    fun savingPhoneLight() = capture(darkTheme = false, state = SAVING)

    @Test
    @Config(qualifiers = PHONE)
    fun savingPhoneDark() = capture(darkTheme = true, state = SAVING)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun savingPhoneLightLargestText() = capture(darkTheme = false, state = SAVING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun savingPhoneDarkLargestText() = capture(darkTheme = true, state = SAVING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun savingTabletLight() = capture(darkTheme = false, state = SAVING)

    @Test
    @Config(qualifiers = TABLET)
    fun savingTabletDark() = capture(darkTheme = true, state = SAVING)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun savingTabletLightLargestText() = capture(darkTheme = false, state = SAVING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun savingTabletDarkLargestText() = capture(darkTheme = true, state = SAVING, fontScale = LARGEST)

    @OptIn(ExperimentalRoborazziApi::class)
    private fun capture(darkTheme: Boolean, state: NotifyPromptUiState, fontScale: Float = 1f) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) {
                NotifyPromptScreen(state, NotifyPromptActions({}, {}, {}, {}, {}))
            }
        }
        compose.waitForIdle()
        captureScreenRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    private companion object {
        const val PHONE = "w411dp-h914dp-xxhdpi"
        const val TABLET = "w1280dp-h800dp-xhdpi"

        // Tall enough for the whole prompt, so nothing past the window's edge is left out of the image.
        const val GERMAN_PHONE = "de-w411dp-h2300dp-xxhdpi"
        const val GERMAN_TABLET = "de-w1280dp-h1600dp-xhdpi"
        const val LARGEST = 2f

        val ASK = NotifyPromptUiState(deviceZone = "Europe/London")
        val EVERY = ASK.copy(pickedMode = NotifyMode.EVERY, pickedQuietHours = false)
        val FAILED = ASK.copy(saveFailed = true)
        val SAVING = ASK.copy(step = NotifyStep.SAVING)
    }
}
