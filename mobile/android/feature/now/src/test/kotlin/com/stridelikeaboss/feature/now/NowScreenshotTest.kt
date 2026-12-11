package com.stridelikeaboss.feature.now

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
import java.time.Duration
import java.util.TimeZone
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** Now as the AndroidMain board draws it, in a window tall enough to hold the whole screen. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class NowScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun phoneLight() = capture(darkTheme = false)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun phoneDark() = capture(darkTheme = true)

    @Test
    @Config(qualifiers = TALL_TABLET)
    fun tabletLight() = capture(darkTheme = false)

    @Test
    @Config(qualifiers = TALL_TABLET)
    fun tabletDark() = capture(darkTheme = true)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun phoneLightLargestText() = capture(darkTheme = false, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun phoneDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun loadingLight() = capture(darkTheme = false, state = LOADING)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun loadingDark() = capture(darkTheme = true, state = LOADING)

    @Test
    @Config(qualifiers = TALL_TABLET)
    fun loadingLightTablet() = capture(darkTheme = false, state = LOADING)

    @Test
    @Config(qualifiers = TALL_TABLET)
    fun loadingDarkTablet() = capture(darkTheme = true, state = LOADING)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun loadingLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = LOADING)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun loadingDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = LOADING)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun emptyLight() = capture(darkTheme = false, state = EMPTY)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun emptyDark() = capture(darkTheme = true, state = EMPTY)

    @Test
    @Config(qualifiers = TALL_TABLET)
    fun emptyLightTablet() = capture(darkTheme = false, state = EMPTY)

    @Test
    @Config(qualifiers = TALL_TABLET)
    fun emptyDarkTablet() = capture(darkTheme = true, state = EMPTY)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun emptyLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = EMPTY)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun emptyDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = EMPTY)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun nothingSavedLight() = capture(darkTheme = false, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun nothingSavedDark() = capture(darkTheme = true, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = TALL_TABLET)
    fun nothingSavedLightTablet() = capture(darkTheme = false, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = TALL_TABLET)
    fun nothingSavedDarkTablet() = capture(darkTheme = true, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun nothingSavedLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun nothingSavedDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun offlineLight() = capture(darkTheme = false, state = OFFLINE)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun offlineDark() = capture(darkTheme = true, state = OFFLINE)

    @Test
    @Config(qualifiers = TALL_TABLET)
    fun offlineLightTablet() = capture(darkTheme = false, state = OFFLINE)

    @Test
    @Config(qualifiers = TALL_TABLET)
    fun offlineDarkTablet() = capture(darkTheme = true, state = OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun offlineLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun offlineDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun tabletLightLargestText() = capture(darkTheme = false, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun tabletDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun loadingLightTabletLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = LOADING)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun loadingDarkTabletLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = LOADING)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun emptyLightTabletLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = EMPTY)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun emptyDarkTabletLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = EMPTY)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun nothingSavedLightTabletLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun nothingSavedDarkTabletLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun offlineLightTabletLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun offlineDarkTabletLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = OFFLINE)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun movedLight() = capture(darkTheme = false, state = MOVED)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun movedDark() = capture(darkTheme = true, state = MOVED)

    @Test
    @Config(qualifiers = TALL_TABLET)
    fun movedLightTablet() = capture(darkTheme = false, state = MOVED)

    @Test
    @Config(qualifiers = TALL_TABLET)
    fun movedDarkTablet() = capture(darkTheme = true, state = MOVED)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun movedLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = MOVED)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun movedDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = MOVED)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun movedLightTabletLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = MOVED)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun movedDarkTabletLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = MOVED)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun taskMovedLight() = capture(darkTheme = false, state = TASK_MOVED)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun taskMovedDark() = capture(darkTheme = true, state = TASK_MOVED)

    @Test
    @Config(qualifiers = TALL_TABLET)
    fun taskMovedLightTablet() = capture(darkTheme = false, state = TASK_MOVED)

    @Test
    @Config(qualifiers = TALL_TABLET)
    fun taskMovedDarkTablet() = capture(darkTheme = true, state = TASK_MOVED)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun taskMovedLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = TASK_MOVED)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun taskMovedDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = TASK_MOVED)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun taskMovedLightTabletLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = TASK_MOVED)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun taskMovedDarkTabletLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = TASK_MOVED)

    private fun capture(darkTheme: Boolean, fontScale: Float = 1f, state: NowUiState = CARDS) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) {
                Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface)) {
                    NowScreen(
                        state = state,
                        onFilter = {},
                        onAction = { _, _ -> },
                        onOpenBoard = {},
                        onCloseNotice = {},
                        timeZone = UTC
                    )
                }
            }
        }
        compose.onRoot().captureRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    private companion object {
        // The five cards run past either device's height, so these windows hold them all.
        const val TALL_PHONE = "w411dp-h1400dp-xxhdpi"
        const val TALL_TABLET = "w1280dp-h1400dp-xhdpi"
        const val GERMAN_TALL_PHONE = "de-w411dp-h3000dp-xxhdpi"
        const val GERMAN_TALL_TABLET = "de-w1280dp-h2200dp-xhdpi"
        const val LARGEST = 2f

        val UTC: TimeZone = TimeZone.getTimeZone("UTC")
        val CARDS = NowUiState(
            cards = NowDecisions.all.map { decision -> NowCard.of(decision, NOW) },
            counts = NowDecisions.counts,
            fetchedAt = NOW,
            hasAnswer = true
        )
        val LOADING = NowUiState()
        val EMPTY = NowUiState(counts = NowDecisions.counts.copy(waiting = 0, heldUp = 0), hasAnswer = true)
        val NOTHING_SAVED = NowUiState(online = false)
        val OFFLINE = CARDS.copy(fetchedAt = NOW.minus(Duration.ofHours(2)), online = false)
        val MOVED = CARDS.copy(notice = NowNotice.MOVED_TO_BACKLOG)
        val TASK_MOVED = CARDS.copy(notice = NowNotice.TASK_MOVED)
    }
}
