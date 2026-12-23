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
import java.time.Duration
import java.util.TimeZone
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * The file screen as the AndroidDiff board draws it, with a lone binary file,
 * a capped file kept offline, and the loading, nothing-saved and gone states
 * of the review and of one of its files.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class DiffScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = PHONE)
    fun filePhoneLight() = capture(darkTheme = false, state = FILE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun filePhoneLightLargestText() = capture(darkTheme = false, state = FILE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun filePhoneDark() = capture(darkTheme = true, state = FILE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun filePhoneDarkLargestText() = capture(darkTheme = true, state = FILE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun fileTabletLight() = capture(darkTheme = false, state = FILE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun fileTabletLightLargestText() = capture(darkTheme = false, state = FILE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun fileTabletDark() = capture(darkTheme = true, state = FILE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun fileTabletDarkLargestText() = capture(darkTheme = true, state = FILE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun oneBinaryFilePhoneLight() = capture(darkTheme = false, state = ONE_BINARY_FILE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun oneBinaryFilePhoneLightLargestText() = capture(darkTheme = false, state = ONE_BINARY_FILE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun oneBinaryFilePhoneDark() = capture(darkTheme = true, state = ONE_BINARY_FILE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun oneBinaryFilePhoneDarkLargestText() = capture(darkTheme = true, state = ONE_BINARY_FILE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun oneBinaryFileTabletLight() = capture(darkTheme = false, state = ONE_BINARY_FILE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun oneBinaryFileTabletLightLargestText() = capture(darkTheme = false, state = ONE_BINARY_FILE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun oneBinaryFileTabletDark() = capture(darkTheme = true, state = ONE_BINARY_FILE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun oneBinaryFileTabletDarkLargestText() = capture(darkTheme = true, state = ONE_BINARY_FILE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun cappedOfflinePhoneLight() = capture(darkTheme = false, state = CAPPED_OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun cappedOfflinePhoneLightLargestText() = capture(darkTheme = false, state = CAPPED_OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun cappedOfflinePhoneDark() = capture(darkTheme = true, state = CAPPED_OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun cappedOfflinePhoneDarkLargestText() = capture(darkTheme = true, state = CAPPED_OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun cappedOfflineTabletLight() = capture(darkTheme = false, state = CAPPED_OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun cappedOfflineTabletLightLargestText() = capture(darkTheme = false, state = CAPPED_OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun cappedOfflineTabletDark() = capture(darkTheme = true, state = CAPPED_OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun cappedOfflineTabletDarkLargestText() = capture(darkTheme = true, state = CAPPED_OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun loadingPhoneLight() = capture(darkTheme = false, state = LOADING)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun loadingPhoneLightLargestText() = capture(darkTheme = false, state = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun loadingPhoneDark() = capture(darkTheme = true, state = LOADING)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun loadingPhoneDarkLargestText() = capture(darkTheme = true, state = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun loadingTabletLight() = capture(darkTheme = false, state = LOADING)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun loadingTabletLightLargestText() = capture(darkTheme = false, state = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun loadingTabletDark() = capture(darkTheme = true, state = LOADING)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun loadingTabletDarkLargestText() = capture(darkTheme = true, state = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun nothingSavedPhoneLight() = capture(darkTheme = false, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun nothingSavedPhoneLightLargestText() = capture(darkTheme = false, state = NOTHING_SAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun nothingSavedPhoneDark() = capture(darkTheme = true, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun nothingSavedPhoneDarkLargestText() = capture(darkTheme = true, state = NOTHING_SAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun nothingSavedTabletLight() = capture(darkTheme = false, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun nothingSavedTabletLightLargestText() = capture(darkTheme = false, state = NOTHING_SAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun nothingSavedTabletDark() = capture(darkTheme = true, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun nothingSavedTabletDarkLargestText() = capture(darkTheme = true, state = NOTHING_SAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun gonePhoneLight() = capture(darkTheme = false, state = GONE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun gonePhoneLightLargestText() = capture(darkTheme = false, state = GONE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun gonePhoneDark() = capture(darkTheme = true, state = GONE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun gonePhoneDarkLargestText() = capture(darkTheme = true, state = GONE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun goneTabletLight() = capture(darkTheme = false, state = GONE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun goneTabletLightLargestText() = capture(darkTheme = false, state = GONE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun goneTabletDark() = capture(darkTheme = true, state = GONE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun goneTabletDarkLargestText() = capture(darkTheme = true, state = GONE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun filesLoadingPhoneLight() = capture(darkTheme = false, state = FILES_LOADING)

    @Test
    @Config(qualifiers = PHONE)
    fun filesLoadingPhoneDark() = capture(darkTheme = true, state = FILES_LOADING)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun filesLoadingPhoneLightLargestText() = capture(darkTheme = false, state = FILES_LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun filesLoadingPhoneDarkLargestText() = capture(darkTheme = true, state = FILES_LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun filesLoadingTabletLight() = capture(darkTheme = false, state = FILES_LOADING)

    @Test
    @Config(qualifiers = TABLET)
    fun filesLoadingTabletDark() = capture(darkTheme = true, state = FILES_LOADING)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun filesLoadingTabletLightLargestText() = capture(darkTheme = false, state = FILES_LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun filesLoadingTabletDarkLargestText() = capture(darkTheme = true, state = FILES_LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun pageUnsavedPhoneLight() = capture(darkTheme = false, state = PAGE_UNSAVED)

    @Test
    @Config(qualifiers = PHONE)
    fun pageUnsavedPhoneDark() = capture(darkTheme = true, state = PAGE_UNSAVED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun pageUnsavedPhoneLightLargestText() = capture(darkTheme = false, state = PAGE_UNSAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun pageUnsavedPhoneDarkLargestText() = capture(darkTheme = true, state = PAGE_UNSAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun pageUnsavedTabletLight() = capture(darkTheme = false, state = PAGE_UNSAVED)

    @Test
    @Config(qualifiers = TABLET)
    fun pageUnsavedTabletDark() = capture(darkTheme = true, state = PAGE_UNSAVED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun pageUnsavedTabletLightLargestText() = capture(darkTheme = false, state = PAGE_UNSAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun pageUnsavedTabletDarkLargestText() = capture(darkTheme = true, state = PAGE_UNSAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun pageGonePhoneLight() = capture(darkTheme = false, state = PAGE_GONE)

    @Test
    @Config(qualifiers = PHONE)
    fun pageGonePhoneDark() = capture(darkTheme = true, state = PAGE_GONE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun pageGonePhoneLightLargestText() = capture(darkTheme = false, state = PAGE_GONE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun pageGonePhoneDarkLargestText() = capture(darkTheme = true, state = PAGE_GONE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun pageGoneTabletLight() = capture(darkTheme = false, state = PAGE_GONE)

    @Test
    @Config(qualifiers = TABLET)
    fun pageGoneTabletDark() = capture(darkTheme = true, state = PAGE_GONE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun pageGoneTabletLightLargestText() = capture(darkTheme = false, state = PAGE_GONE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun pageGoneTabletDarkLargestText() = capture(darkTheme = true, state = PAGE_GONE, fontScale = LARGEST)

    private fun capture(darkTheme: Boolean, state: DiffUiState, fontScale: Float = 1f) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) {
                Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface)) {
                    DiffScreen(state = state, actions = DiffActions({}, {}, {}, {}), timeZone = UTC)
                }
            }
        }
        compose.onRoot().captureRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    private companion object {
        // Tall enough for the whole file, so nothing past the window's edge is left out of the image.
        const val PHONE = "w411dp-h1400dp-xxhdpi"
        const val TABLET = "w1280dp-h1400dp-xhdpi"
        const val GERMAN_PHONE = "de-w411dp-h2600dp-xxhdpi"
        const val GERMAN_TABLET = "de-w1280dp-h2200dp-xhdpi"
        const val LARGEST = 2f

        val UTC: TimeZone = TimeZone.getTimeZone("UTC")

        val SHOWN = DiffUiState(
            taskId = Reviews.TASK_ID,
            files = Reviews.seatCount.files.sortedBy { file -> !file.flagged },
            filesVersion = Reviews.FILES_VERSION
        )

        // The flagged HEEx file the board draws, first of the six, with a note on its line and one on the file.
        val FILE = SHOWN.copy(pages = mapOf(Diffs.heex.index to DiffPage(DiffContent(Diffs.heex), NOW)))

        // The review's only stored diff is a binary file, so Previous and Next are off.
        val ONE_BINARY_FILE = DiffUiState(
            taskId = Reviews.TASK_ID,
            files = listOf(Reviews.file(0, "priv/static/images/seats.png", null, null, flagged = false)),
            filesVersion = Reviews.FILES_VERSION,
            pages = mapOf(
                0 to DiffPage(
                    DiffContent(
                        Diffs.of(
                            0,
                            "priv/static/images/seats.png"
                        ).copy(lines = emptyList(), additions = null, deletions = null)
                    ),
                    NOW
                )
            )
        )

        // The cache's copy of a file the server cut at its cap, shown while the device is offline.
        val CAPPED_OFFLINE = SHOWN.copy(
            online = false,
            pages = mapOf(
                Diffs.heex.index to DiffPage(
                    DiffContent(Diffs.heex.copy(truncated = true, notes = emptyList())),
                    NOW.minus(Duration.ofHours(2)),
                    lastLoadFailed = true
                )
            )
        )
        val LOADING = SHOWN
        val NOTHING_SAVED = DiffUiState(taskId = Reviews.TASK_ID, online = false, reviewFailed = true)
        val GONE = DiffUiState(taskId = Reviews.TASK_ID, reviewGone = true)

        // No file is known yet, so Previous and Next are off.
        val FILES_LOADING = DiffUiState(taskId = Reviews.TASK_ID)

        // One file of a review that shows, so Next still leads to the others.
        val PAGE_UNSAVED = SHOWN.copy(
            online = false,
            pages = mapOf(Diffs.heex.index to DiffPage(lastLoadFailed = true))
        )
        val PAGE_GONE = SHOWN.copy(pages = mapOf(Diffs.heex.index to DiffPage(gone = true)))
    }
}
