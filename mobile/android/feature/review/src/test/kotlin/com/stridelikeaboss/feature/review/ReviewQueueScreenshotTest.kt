package com.stridelikeaboss.feature.review

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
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

/** The queue as the AndroidReviewQueue board draws it on a phone, and as AndroidTabletReview's column on a tablet. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ReviewQueueScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun rowsPhoneLight() = capture(darkTheme = false, state = ROWS)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun rowsPhoneDark() = capture(darkTheme = true, state = ROWS)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun rowsPhoneLightLargestText() = capture(darkTheme = false, state = ROWS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun rowsPhoneDarkLargestText() = capture(darkTheme = true, state = ROWS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TALL_TABLET)
    fun rowsTabletLight() = capture(darkTheme = false, state = ROWS)

    @Test
    @Config(qualifiers = TALL_TABLET)
    fun rowsTabletDark() = capture(darkTheme = true, state = ROWS)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun rowsTabletLightLargestText() = capture(darkTheme = false, state = ROWS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun rowsTabletDarkLargestText() = capture(darkTheme = true, state = ROWS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun offlinePhoneLight() = capture(darkTheme = false, state = OFFLINE)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun offlinePhoneDark() = capture(darkTheme = true, state = OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun offlinePhoneLightLargestText() = capture(darkTheme = false, state = OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun offlinePhoneDarkLargestText() = capture(darkTheme = true, state = OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TALL_TABLET)
    fun offlineTabletLight() = capture(darkTheme = false, state = OFFLINE)

    @Test
    @Config(qualifiers = TALL_TABLET)
    fun offlineTabletDark() = capture(darkTheme = true, state = OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun offlineTabletLightLargestText() = capture(darkTheme = false, state = OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun offlineTabletDarkLargestText() = capture(darkTheme = true, state = OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun emptyPhoneLight() = capture(darkTheme = false, state = EMPTY)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun emptyPhoneDark() = capture(darkTheme = true, state = EMPTY)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun emptyPhoneLightLargestText() = capture(darkTheme = false, state = EMPTY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun emptyPhoneDarkLargestText() = capture(darkTheme = true, state = EMPTY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TALL_TABLET)
    fun emptyTabletLight() = capture(darkTheme = false, state = EMPTY)

    @Test
    @Config(qualifiers = TALL_TABLET)
    fun emptyTabletDark() = capture(darkTheme = true, state = EMPTY)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun emptyTabletLightLargestText() = capture(darkTheme = false, state = EMPTY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun emptyTabletDarkLargestText() = capture(darkTheme = true, state = EMPTY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun loadingPhoneLight() = capture(darkTheme = false, state = LOADING)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun loadingPhoneDark() = capture(darkTheme = true, state = LOADING)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun loadingPhoneLightLargestText() = capture(darkTheme = false, state = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun loadingPhoneDarkLargestText() = capture(darkTheme = true, state = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TALL_TABLET)
    fun loadingTabletLight() = capture(darkTheme = false, state = LOADING)

    @Test
    @Config(qualifiers = TALL_TABLET)
    fun loadingTabletDark() = capture(darkTheme = true, state = LOADING)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun loadingTabletLightLargestText() = capture(darkTheme = false, state = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun loadingTabletDarkLargestText() = capture(darkTheme = true, state = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun nothingSavedPhoneLight() = capture(darkTheme = false, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun nothingSavedPhoneDark() = capture(darkTheme = true, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun nothingSavedPhoneLightLargestText() = capture(darkTheme = false, state = NOTHING_SAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun nothingSavedPhoneDarkLargestText() = capture(darkTheme = true, state = NOTHING_SAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TALL_TABLET)
    fun nothingSavedTabletLight() = capture(darkTheme = false, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = TALL_TABLET)
    fun nothingSavedTabletDark() = capture(darkTheme = true, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun nothingSavedTabletLightLargestText() = capture(darkTheme = false, state = NOTHING_SAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun nothingSavedTabletDarkLargestText() = capture(darkTheme = true, state = NOTHING_SAVED, fontScale = LARGEST)

    /**
     * The tablet's window is wide enough for the rail, so the queue draws as its column there, as the shell
     * asks, from the queue the server sends a tablet.
     */
    private fun capture(darkTheme: Boolean, state: (tablet: Boolean) -> ReviewQueueUiState, fontScale: Float = 1f) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) {
                Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface)) {
                    val wide = LocalConfiguration.current.screenWidthDp >= RAIL_WIDTH_DP
                    val queue = state(wide)
                    if (wide) {
                        val workspace = ReviewWorkspaceUiState(placeholder = queue.workspaceText)
                        ReviewWorkspaceScreen(workspace, queue, Workspaces.noActions, timeZone = UTC)
                    } else {
                        ReviewQueueScreen(queue, onOpen = {}, onRefresh = {}, timeZone = UTC)
                    }
                }
            }
        }
        compose.onRoot().captureRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    private companion object {
        // The three cards run long at 200% in German, so these windows hold them all.
        const val TALL_PHONE = "w411dp-h914dp-xxhdpi"
        const val TALL_TABLET = "w1280dp-h900dp-xhdpi"
        const val GERMAN_TALL_PHONE = "de-w411dp-h2400dp-xxhdpi"
        const val GERMAN_TALL_TABLET = "de-w1280dp-h2400dp-xhdpi"
        const val LARGEST = 2f
        const val RAIL_WIDTH_DP = 600

        val UTC: TimeZone = TimeZone.getTimeZone("UTC")
        val ROWS: (Boolean) -> ReviewQueueUiState = { tablet -> rows(tablet) }
        val OFFLINE: (Boolean) -> ReviewQueueUiState = { tablet ->
            rows(tablet).copy(fetchedAt = NOW.minus(Duration.ofHours(2)), online = false)
        }
        val EMPTY: (Boolean) -> ReviewQueueUiState = { ReviewQueueUiState(fetchedAt = NOW, hasAnswer = true) }
        val LOADING: (Boolean) -> ReviewQueueUiState = { ReviewQueueUiState() }
        val NOTHING_SAVED: (Boolean) -> ReviewQueueUiState = { ReviewQueueUiState(online = false) }

        fun rows(tablet: Boolean): ReviewQueueUiState = ReviewQueueUiState(
            rows = (if (tablet) QueuedReviews.onTablet else QueuedReviews.all).map { review ->
                ReviewQueueRow.of(review, NOW)
            },
            fetchedAt = NOW,
            hasAnswer = true
        )
    }
}
