package com.stridelikeaboss.app.widget

import android.widget.FrameLayout
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.captureRoboImage
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.testing.StrideRoborazzi
import java.time.Duration
import kotlinx.coroutines.test.runTest
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * The widget as a launcher draws it: Glance's RemoteViews, applied to a view
 * of the size the artboard gives them. [COUNTS] is the list as small and as
 * medium; [STATES] is what it says when there is no list to show.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class DecisionsWidgetScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = PHONE)
    fun countsPhoneLight() = capture(darkTheme = false, state = COUNTS)

    @Test
    @Config(qualifiers = PHONE)
    fun countsPhoneDark() = capture(darkTheme = true, state = COUNTS)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun countsPhoneLightLargestText() = capture(darkTheme = false, state = COUNTS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun countsPhoneDarkLargestText() = capture(darkTheme = true, state = COUNTS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun countsTabletLight() = capture(darkTheme = false, state = COUNTS)

    @Test
    @Config(qualifiers = TABLET)
    fun countsTabletDark() = capture(darkTheme = true, state = COUNTS)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun countsTabletLightLargestText() = capture(darkTheme = false, state = COUNTS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun countsTabletDarkLargestText() = capture(darkTheme = true, state = COUNTS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun statesPhoneLight() = capture(darkTheme = false, state = STATES)

    @Test
    @Config(qualifiers = PHONE)
    fun statesPhoneDark() = capture(darkTheme = true, state = STATES)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun statesPhoneLightLargestText() = capture(darkTheme = false, state = STATES, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun statesPhoneDarkLargestText() = capture(darkTheme = true, state = STATES, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun statesTabletLight() = capture(darkTheme = false, state = STATES)

    @Test
    @Config(qualifiers = TABLET)
    fun statesTabletDark() = capture(darkTheme = true, state = STATES)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun statesTabletLightLargestText() = capture(darkTheme = false, state = STATES, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun statesTabletDarkLargestText() = capture(darkTheme = true, state = STATES, fontScale = LARGEST)

    private class Placed(val data: DecisionsWidgetData, val size: DpSize)

    private fun capture(darkTheme: Boolean, state: List<Placed>, fontScale: Float = 1f) = runTest {
        RuntimeEnvironment.setQualifiers(if (darkTheme) "+night" else "+notnight")
        RuntimeEnvironment.setFontScale(fontScale)
        val views = state.map { placed ->
            placed.size to WidgetDrawing.remoteViews(WidgetSamples.context, placed.data, placed.size)
        }
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) {
                Column(
                    Modifier.testTag(HOME).background(MaterialTheme.colorScheme.surfaceDim).padding(16.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    for ((size, view) in views) {
                        AndroidView(
                            factory = { context -> FrameLayout(context).apply { addView(view.apply(context, this)) } },
                            modifier = Modifier.size(size)
                        )
                    }
                }
            }
        }
        compose.onNodeWithTag(HOME).captureRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    private companion object {
        const val PHONE = "w411dp-h1600dp-xhdpi"
        const val GERMAN_PHONE = "de-w411dp-h1600dp-xhdpi"
        const val TABLET = "w1280dp-h1600dp-xhdpi"
        const val GERMAN_TABLET = "de-w1280dp-h1600dp-xhdpi"
        const val LARGEST = 2f
        const val HOME = "home"

        val COUNTS = listOf(
            Placed(WidgetSamples.data(), WidgetSamples.SMALL),
            Placed(WidgetSamples.data(), WidgetSamples.MEDIUM),
            Placed(WidgetSamples.data(age = Duration.ofHours(30)), WidgetSamples.SMALL),
            Placed(WidgetSamples.data(age = Duration.ofHours(30)), WidgetSamples.MEDIUM)
        )

        val STATES = listOf(
            Placed(WidgetSamples.data(emptyList()), WidgetSamples.SMALL),
            Placed(WidgetSamples.data(emptyList()), WidgetSamples.MEDIUM),
            Placed(DecisionsWidgetData.SignedOut, WidgetSamples.SMALL),
            Placed(DecisionsWidgetData.SignedOut, WidgetSamples.MEDIUM),
            Placed(DecisionsWidgetData.NotLoaded, WidgetSamples.SMALL),
            Placed(DecisionsWidgetData.Unavailable, WidgetSamples.SMALL)
        )
    }
}
