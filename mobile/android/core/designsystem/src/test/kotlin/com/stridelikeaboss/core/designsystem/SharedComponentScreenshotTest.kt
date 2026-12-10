package com.stridelikeaboss.core.designsystem

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.text.TextLayoutResult
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.captureRoboImage
import com.stridelikeaboss.core.designsystem.testing.StrideRoborazzi
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * The shared components in both themes, at 100% and at 200% font scale; the
 * 200% images are in German, whose labels run longest. The pills gallery
 * holds the verdict and status pills, the priority dots, the avatars in their
 * three sizes, the progress bars (with zero and blocked tasks) and the
 * offline banner; the cards gallery holds the decision cards, a goal section and the
 * diff lines, one of them longer than the screen and two with Markdown and a
 * link in their text. The task's "each shared composable in light and dark
 * at 100% and 200% font scale" is the eight `pills` and `cards` images, and
 * "a long German label wraps without clipping" is the two `longGermanLabel`
 * ones. The components fill the width a screen gives them, so the phone's
 * width is the one shot; the windows are tall enough to hold each gallery,
 * which each test checks before it records.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class SharedComponentScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = PHONE)
    fun pillsLight() = capture(darkTheme = false) { PillsGallery() }

    @Test
    @Config(qualifiers = PHONE)
    fun pillsDark() = capture(darkTheme = true) { PillsGallery() }

    @Test
    @Config(qualifiers = "de-$PHONE_TALL")
    fun pillsLightLargestText() = capture(darkTheme = false, fontScale = LARGEST) { PillsGallery() }

    @Test
    @Config(qualifiers = "de-$PHONE_TALL")
    fun pillsDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST) { PillsGallery() }

    @Test
    @Config(qualifiers = PHONE)
    fun cardsLight() = capture(darkTheme = false) { CardsGallery() }

    @Test
    @Config(qualifiers = PHONE)
    fun cardsDark() = capture(darkTheme = true) { CardsGallery() }

    @Test
    @Config(qualifiers = "de-$PHONE_TALL")
    fun cardsLightLargestText() = capture(darkTheme = false, fontScale = LARGEST) { CardsGallery() }

    @Test
    @Config(qualifiers = "de-$PHONE_TALL")
    fun cardsDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST) { CardsGallery() }

    @Test
    @Config(qualifiers = "de-$NARROW_TALL")
    fun longGermanLabelLight() = captureLongGerman(darkTheme = false)

    @Test
    @Config(qualifiers = "de-$NARROW_TALL")
    fun longGermanLabelDark() = captureLongGerman(darkTheme = true)

    private fun captureLongGerman(darkTheme: Boolean) {
        capture(darkTheme = darkTheme, fontScale = LARGEST) { LongGermanGallery() }
        val layout = textLayout("VOM AGENTEN FREIGEGEBEN")
        assertTrue("the kind label wraps", layout.lineCount >= 2)
        assertFalse("the kind label is not clipped", layout.hasVisualOverflow)
    }

    private fun capture(darkTheme: Boolean, fontScale: Float = 1f, content: @Composable () -> Unit) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) {
                Box(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) { content() }
            }
        }
        val gallery = compose.onNodeWithTag(SharedComponentSamples.GALLERY).getUnclippedBoundsInRoot()
        val window = compose.onRoot().getUnclippedBoundsInRoot()
        assertTrue("the window holds the whole gallery", gallery.bottom <= window.bottom)
        compose.onNodeWithTag(
            SharedComponentSamples.GALLERY
        ).captureRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    private fun textLayout(text: String): TextLayoutResult {
        val layouts = mutableListOf<TextLayoutResult>()
        compose
            .onNodeWithText(text, useUnmergedTree = true)
            .fetchSemanticsNode()
            .config[SemanticsActions.GetTextLayoutResult]
            .action
            ?.invoke(layouts)
        return layouts.single()
    }

    private companion object {
        const val PHONE = "w411dp-h1600dp-xhdpi"
        const val PHONE_TALL = "w411dp-h3200dp-xhdpi"
        const val NARROW_TALL = "w320dp-h2400dp-xhdpi"
        const val LARGEST = 2f
    }
}
