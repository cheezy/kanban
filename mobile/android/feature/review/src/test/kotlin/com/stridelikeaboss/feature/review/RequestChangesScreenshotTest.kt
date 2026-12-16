package com.stridelikeaboss.feature.review

import android.view.View
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.testing.StrideRoborazzi
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.util.ReflectionHelpers

/** AndroidChanges' Request changes sheet in its states, in light and dark, on the phone and the tablet, at 100% and 200%. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class RequestChangesScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = PHONE)
    fun emptyLight() = capture(darkTheme = false, state = EMPTY)

    @Test
    @Config(qualifiers = PHONE)
    fun emptyDark() = capture(darkTheme = true, state = EMPTY)

    @Test
    @Config(qualifiers = TABLET)
    fun emptyLightTablet() = capture(darkTheme = false, state = EMPTY)

    @Test
    @Config(qualifiers = TABLET)
    fun emptyDarkTablet() = capture(darkTheme = true, state = EMPTY)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun emptyLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = EMPTY)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun emptyDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = EMPTY)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun emptyLightTabletLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = EMPTY)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun emptyDarkTabletLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = EMPTY)

    @Test
    @Config(qualifiers = PHONE)
    fun writtenLight() = capture(darkTheme = false, state = WRITTEN)

    @Test
    @Config(qualifiers = PHONE)
    fun writtenDark() = capture(darkTheme = true, state = WRITTEN)

    @Test
    @Config(qualifiers = TABLET)
    fun writtenLightTablet() = capture(darkTheme = false, state = WRITTEN)

    @Test
    @Config(qualifiers = TABLET)
    fun writtenDarkTablet() = capture(darkTheme = true, state = WRITTEN)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun writtenLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = WRITTEN)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun writtenDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = WRITTEN)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun writtenLightTabletLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = WRITTEN)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun writtenDarkTabletLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = WRITTEN)

    @Test
    @Config(qualifiers = PHONE)
    fun planRequiredLight() = capture(darkTheme = false, state = PLAN_REQUIRED)

    @Test
    @Config(qualifiers = PHONE)
    fun planRequiredDark() = capture(darkTheme = true, state = PLAN_REQUIRED)

    @Test
    @Config(qualifiers = TABLET)
    fun planRequiredLightTablet() = capture(darkTheme = false, state = PLAN_REQUIRED)

    @Test
    @Config(qualifiers = TABLET)
    fun planRequiredDarkTablet() = capture(darkTheme = true, state = PLAN_REQUIRED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun planRequiredLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = PLAN_REQUIRED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun planRequiredDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = PLAN_REQUIRED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun planRequiredLightTabletLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = PLAN_REQUIRED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun planRequiredDarkTabletLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = PLAN_REQUIRED)

    @Test
    @Config(qualifiers = PHONE)
    fun failedLight() = capture(darkTheme = false, state = FAILED)

    @Test
    @Config(qualifiers = PHONE)
    fun failedDark() = capture(darkTheme = true, state = FAILED)

    @Test
    @Config(qualifiers = TABLET)
    fun failedLightTablet() = capture(darkTheme = false, state = FAILED)

    @Test
    @Config(qualifiers = TABLET)
    fun failedDarkTablet() = capture(darkTheme = true, state = FAILED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun failedLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = FAILED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun failedDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = FAILED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun failedLightTabletLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = FAILED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun failedDarkTabletLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = FAILED)

    @Test
    @Config(qualifiers = PHONE)
    fun sendingLight() = capture(darkTheme = false, state = SENDING)

    @Test
    @Config(qualifiers = PHONE)
    fun sendingDark() = capture(darkTheme = true, state = SENDING)

    @Test
    @Config(qualifiers = TABLET)
    fun sendingLightTablet() = capture(darkTheme = false, state = SENDING)

    @Test
    @Config(qualifiers = TABLET)
    fun sendingDarkTablet() = capture(darkTheme = true, state = SENDING)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun sendingLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = SENDING)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun sendingDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = SENDING)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun sendingLightTabletLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = SENDING)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun sendingDarkTabletLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = SENDING)

    private fun capture(darkTheme: Boolean, fontScale: Float = 1f, state: RequestChangesUiState) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) { RequestChangesSheet(state, NO_ACTIONS) }
        }
        compose.waitForIdle()
        clearSheetFocus()
        captureScreenRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    /** Robolectric's sheet window gives the field a focus a phone does not; the emulator test proves the phone's. */
    private fun clearSheetFocus() {
        val global = ReflectionHelpers.callStaticMethod<Any>(
            Class.forName("android.view.WindowManagerGlobal"),
            "getInstance"
        )
        val roots = ReflectionHelpers.getField<List<View>>(global, "mViews")
        compose.runOnUiThread { roots.last().findFocus()?.clearFocus() }
        compose.waitForIdle()
    }

    private companion object {
        const val PHONE = "w411dp-h914dp-xxhdpi"
        const val TABLET = "w1280dp-h800dp-xhdpi"
        const val GERMAN_PHONE = "de-w411dp-h1400dp-xxhdpi"
        const val GERMAN_TABLET = "de-w1280dp-h1400dp-xhdpi"
        const val LARGEST = 2f

        val NO_ACTIONS = RequestChangesActions(
            onType = {},
            onAdd = {},
            onSend = {},
            onDismiss = {},
            onDismissPlan = {},
            onSeePlans = {}
        )

        val EMPTY = RequestChangesUiState(target = seatCountTarget())
        val WRITTEN = EMPTY.copy(text = "Move the member query into Organizations.\n\n${Reviews.FAILED_NOTE}")
        val PLAN_REQUIRED = WRITTEN.copy(planRequired = true)
        val FAILED = WRITTEN.copy(problem = RequestChangesProblem.FAILED)
        val SENDING = WRITTEN.copy(sending = true)
    }
}
