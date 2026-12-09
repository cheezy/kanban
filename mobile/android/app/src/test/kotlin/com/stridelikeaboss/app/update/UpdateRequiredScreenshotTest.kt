package com.stridelikeaboss.app.update

import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onRoot
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.captureRoboImage
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.testing.StrideRoborazzi
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * The Update required screen on the phone and the tablet, in both themes, at
 * 100% and at 200% font scale; the 200% images are in German, whose labels run
 * longest.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class UpdateRequiredScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = PHONE)
    fun phoneLight() = capture(darkTheme = false)

    @Test
    @Config(qualifiers = PHONE)
    fun phoneDark() = capture(darkTheme = true)

    @Test
    @Config(qualifiers = "de-$PHONE")
    fun phoneLightLargestText() = capture(darkTheme = false, fontScale = LARGEST)

    @Test
    @Config(qualifiers = "de-$PHONE")
    fun phoneDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun tabletLight() = capture(darkTheme = false)

    @Test
    @Config(qualifiers = TABLET)
    fun tabletDark() = capture(darkTheme = true)

    @Test
    @Config(qualifiers = "de-$TABLET")
    fun tabletLightLargestText() = capture(darkTheme = false, fontScale = LARGEST)

    @Test
    @Config(qualifiers = "de-$TABLET")
    fun tabletDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST)

    private fun capture(darkTheme: Boolean, fontScale: Float = 1f) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent { StrideTheme(darkTheme = darkTheme) { UpdateRequiredScreen(onOpenStore = {}) } }
        compose.onRoot().captureRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    private companion object {
        const val PHONE = "w411dp-h914dp-xxhdpi"
        const val TABLET = "w1280dp-h800dp-xhdpi"
        const val LARGEST = 2f
    }
}
