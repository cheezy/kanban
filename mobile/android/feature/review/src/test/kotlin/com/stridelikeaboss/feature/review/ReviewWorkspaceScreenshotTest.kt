package com.stridelikeaboss.feature.review

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onRoot
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.captureRoboImage
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.testing.StrideRoborazzi
import java.util.TimeZone
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * The workspace in light and dark at 100% and 200% font scale, as the
 * AndroidTabletReview board draws it beside the rail, and in the narrowest
 * window with a rail, where the spec sits above the file.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ReviewWorkspaceScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = TABLET)
    fun pickedTabletLight() = capture(darkTheme = false, state = PICKED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun pickedTabletLightLargestText() = capture(darkTheme = false, state = PICKED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun pickedTabletDark() = capture(darkTheme = true, state = PICKED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun pickedTabletDarkLargestText() = capture(darkTheme = true, state = PICKED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = NARROWEST)
    fun pickedNarrowestLight() = capture(darkTheme = false, state = PICKED)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun pickedNarrowestLightLargestText() = capture(darkTheme = false, state = PICKED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = NARROWEST)
    fun pickedNarrowestDark() = capture(darkTheme = true, state = PICKED)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun pickedNarrowestDarkLargestText() = capture(darkTheme = true, state = PICKED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun decidedTabletLight() = capture(darkTheme = false, state = DECIDED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun decidedTabletLightLargestText() = capture(darkTheme = false, state = DECIDED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun decidedTabletDark() = capture(darkTheme = true, state = DECIDED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun decidedTabletDarkLargestText() = capture(darkTheme = true, state = DECIDED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = NARROWEST)
    fun decidedNarrowestLight() = capture(darkTheme = false, state = DECIDED)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun decidedNarrowestLightLargestText() = capture(darkTheme = false, state = DECIDED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = NARROWEST)
    fun decidedNarrowestDark() = capture(darkTheme = true, state = DECIDED)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun decidedNarrowestDarkLargestText() = capture(darkTheme = true, state = DECIDED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun elsewhereTabletLight() = capture(darkTheme = false, state = ELSEWHERE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun elsewhereTabletLightLargestText() = capture(darkTheme = false, state = ELSEWHERE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun elsewhereTabletDark() = capture(darkTheme = true, state = ELSEWHERE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun elsewhereTabletDarkLargestText() = capture(darkTheme = true, state = ELSEWHERE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = NARROWEST)
    fun elsewhereNarrowestLight() = capture(darkTheme = false, state = ELSEWHERE)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun elsewhereNarrowestLightLargestText() = capture(darkTheme = false, state = ELSEWHERE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = NARROWEST)
    fun elsewhereNarrowestDark() = capture(darkTheme = true, state = ELSEWHERE)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun elsewhereNarrowestDarkLargestText() = capture(darkTheme = true, state = ELSEWHERE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun emptyTabletLight() = capture(darkTheme = false, state = EMPTY)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun emptyTabletLightLargestText() = capture(darkTheme = false, state = EMPTY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun emptyTabletDark() = capture(darkTheme = true, state = EMPTY)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun emptyTabletDarkLargestText() = capture(darkTheme = true, state = EMPTY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = NARROWEST)
    fun emptyNarrowestLight() = capture(darkTheme = false, state = EMPTY)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun emptyNarrowestLightLargestText() = capture(darkTheme = false, state = EMPTY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = NARROWEST)
    fun emptyNarrowestDark() = capture(darkTheme = true, state = EMPTY)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun emptyNarrowestDarkLargestText() = capture(darkTheme = true, state = EMPTY, fontScale = LARGEST)

    private fun capture(darkTheme: Boolean, state: ReviewWorkspaceUiState, fontScale: Float = 1f) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) {
                Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface)) {
                    val queue = if (state.picked == null) NO_REVIEWS else Workspaces.queue
                    ReviewWorkspaceScreen(state, queue, Workspaces.noActions, timeZone = UTC)
                }
            }
        }
        compose.onRoot().captureRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    private companion object {
        // The window less the 88 dp rail, tall enough for the whole spec and file.
        const val TABLET = "w1192dp-h1700dp-xhdpi"
        const val GERMAN_TABLET = "de-w1192dp-h4200dp-xhdpi"
        const val NARROWEST = "w512dp-h2700dp-xhdpi"
        const val GERMAN_NARROWEST = "de-w512dp-h7600dp-xhdpi"
        const val LARGEST = 2f

        val UTC: TimeZone = TimeZone.getTimeZone("UTC")
        val PICKED = Workspaces.picked
        val DECIDED = Workspaces.decided
        val ELSEWHERE = Workspaces.elsewhere
        val EMPTY = Workspaces.empty
        val NO_REVIEWS = ReviewQueueUiState(fetchedAt = NOW, hasAnswer = true)
    }
}
