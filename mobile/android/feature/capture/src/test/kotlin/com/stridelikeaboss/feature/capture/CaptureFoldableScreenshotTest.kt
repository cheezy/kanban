package com.stridelikeaboss.feature.capture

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
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** The New task sheet, filled in, on a foldable's two displays. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class CaptureFoldableScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun filledOuterLight() = capture(darkTheme = false, state = FILLED)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun filledOuterDark() = capture(darkTheme = true, state = FILLED)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun filledInnerLight() = capture(darkTheme = false, state = FILLED)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun filledInnerDark() = capture(darkTheme = true, state = FILLED)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun filledOuterLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = FILLED)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun filledOuterDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = FILLED)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET)
    fun filledInnerLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = FILLED)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET)
    fun filledInnerDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = FILLED)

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
        // The Pixel Fold's displays; at 200% tall enough for the whole sheet.
        const val OUTER_PHONE = "w411dp-h797dp-420dpi"
        const val INNER_TABLET = "w841dp-h701dp-420dpi"
        const val GERMAN_OUTER_PHONE = "de-w411dp-h2000dp-420dpi"
        const val GERMAN_INNER_TABLET = "de-w841dp-h2000dp-420dpi"
        const val LARGEST = 2f

        val FILLED: @Composable () -> Unit = {
            CaptureSheet(
                Captures.state(
                    title = "Ask legal about the export retention period",
                    about = "They need the answer before the next release."
                ),
                CaptureActions({}, {}, {}, {}, {}, {}, {}, {}, {}, {})
            )
        }
    }
}
