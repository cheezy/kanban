package com.stridelikeaboss.feature.boards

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
 * The read-only task as the Task board's states draw it on Android: the
 * task, opened at its comments, decided and archived, captured, gone,
 * offline, while it loads and with nothing saved.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class TaskDetailScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = PHONE)
    fun taskPhoneLight() = capture(darkTheme = false, state = TASK)

    @Test
    @Config(qualifiers = PHONE)
    fun taskPhoneDark() = capture(darkTheme = true, state = TASK)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun taskPhoneLightLargestText() = capture(darkTheme = false, state = TASK, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun taskPhoneDarkLargestText() = capture(darkTheme = true, state = TASK, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun taskTabletLight() = capture(darkTheme = false, state = TASK)

    @Test
    @Config(qualifiers = TABLET)
    fun taskTabletDark() = capture(darkTheme = true, state = TASK)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun taskTabletLightLargestText() = capture(darkTheme = false, state = TASK, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun taskTabletDarkLargestText() = capture(darkTheme = true, state = TASK, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun commentsPhoneLight() = capture(darkTheme = false, state = COMMENTS)

    @Test
    @Config(qualifiers = PHONE)
    fun commentsPhoneDark() = capture(darkTheme = true, state = COMMENTS)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun commentsPhoneLightLargestText() = capture(darkTheme = false, state = COMMENTS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun commentsPhoneDarkLargestText() = capture(darkTheme = true, state = COMMENTS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun commentsTabletLight() = capture(darkTheme = false, state = COMMENTS)

    @Test
    @Config(qualifiers = TABLET)
    fun commentsTabletDark() = capture(darkTheme = true, state = COMMENTS)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun commentsTabletLightLargestText() = capture(darkTheme = false, state = COMMENTS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun commentsTabletDarkLargestText() = capture(darkTheme = true, state = COMMENTS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun decidedPhoneLight() = capture(darkTheme = false, state = DECIDED)

    @Test
    @Config(qualifiers = PHONE)
    fun decidedPhoneDark() = capture(darkTheme = true, state = DECIDED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun decidedPhoneLightLargestText() = capture(darkTheme = false, state = DECIDED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun decidedPhoneDarkLargestText() = capture(darkTheme = true, state = DECIDED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun decidedTabletLight() = capture(darkTheme = false, state = DECIDED)

    @Test
    @Config(qualifiers = TABLET)
    fun decidedTabletDark() = capture(darkTheme = true, state = DECIDED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun decidedTabletLightLargestText() = capture(darkTheme = false, state = DECIDED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun decidedTabletDarkLargestText() = capture(darkTheme = true, state = DECIDED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun capturedPhoneLight() = capture(darkTheme = false, state = CAPTURED)

    @Test
    @Config(qualifiers = PHONE)
    fun capturedPhoneDark() = capture(darkTheme = true, state = CAPTURED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun capturedPhoneLightLargestText() = capture(darkTheme = false, state = CAPTURED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun capturedPhoneDarkLargestText() = capture(darkTheme = true, state = CAPTURED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun capturedTabletLight() = capture(darkTheme = false, state = CAPTURED)

    @Test
    @Config(qualifiers = TABLET)
    fun capturedTabletDark() = capture(darkTheme = true, state = CAPTURED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun capturedTabletLightLargestText() = capture(darkTheme = false, state = CAPTURED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun capturedTabletDarkLargestText() = capture(darkTheme = true, state = CAPTURED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun gonePhoneLight() = capture(darkTheme = false, state = GONE)

    @Test
    @Config(qualifiers = PHONE)
    fun gonePhoneDark() = capture(darkTheme = true, state = GONE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun gonePhoneLightLargestText() = capture(darkTheme = false, state = GONE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun gonePhoneDarkLargestText() = capture(darkTheme = true, state = GONE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun goneTabletLight() = capture(darkTheme = false, state = GONE)

    @Test
    @Config(qualifiers = TABLET)
    fun goneTabletDark() = capture(darkTheme = true, state = GONE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun goneTabletLightLargestText() = capture(darkTheme = false, state = GONE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun goneTabletDarkLargestText() = capture(darkTheme = true, state = GONE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun longDescriptionPhoneLight() = capture(darkTheme = false, state = LONG)

    @Test
    @Config(qualifiers = PHONE)
    fun longDescriptionPhoneDark() = capture(darkTheme = true, state = LONG)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun longDescriptionPhoneLightLargestText() = capture(darkTheme = false, state = LONG, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun longDescriptionPhoneDarkLargestText() = capture(darkTheme = true, state = LONG, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun longDescriptionTabletLight() = capture(darkTheme = false, state = LONG)

    @Test
    @Config(qualifiers = TABLET)
    fun longDescriptionTabletDark() = capture(darkTheme = true, state = LONG)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun longDescriptionTabletLightLargestText() = capture(darkTheme = false, state = LONG, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun longDescriptionTabletDarkLargestText() = capture(darkTheme = true, state = LONG, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun offlinePhoneLight() = capture(darkTheme = false, state = OFFLINE)

    @Test
    @Config(qualifiers = PHONE)
    fun offlinePhoneDark() = capture(darkTheme = true, state = OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun offlinePhoneLightLargestText() = capture(darkTheme = false, state = OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun offlinePhoneDarkLargestText() = capture(darkTheme = true, state = OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun offlineTabletLight() = capture(darkTheme = false, state = OFFLINE)

    @Test
    @Config(qualifiers = TABLET)
    fun offlineTabletDark() = capture(darkTheme = true, state = OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun offlineTabletLightLargestText() = capture(darkTheme = false, state = OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun offlineTabletDarkLargestText() = capture(darkTheme = true, state = OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun loadingPhoneLight() = capture(darkTheme = false, state = LOADING)

    @Test
    @Config(qualifiers = PHONE)
    fun loadingPhoneDark() = capture(darkTheme = true, state = LOADING)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun loadingPhoneLightLargestText() = capture(darkTheme = false, state = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun loadingPhoneDarkLargestText() = capture(darkTheme = true, state = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun loadingTabletLight() = capture(darkTheme = false, state = LOADING)

    @Test
    @Config(qualifiers = TABLET)
    fun loadingTabletDark() = capture(darkTheme = true, state = LOADING)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun loadingTabletLightLargestText() = capture(darkTheme = false, state = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun loadingTabletDarkLargestText() = capture(darkTheme = true, state = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun nothingSavedPhoneLight() = capture(darkTheme = false, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = PHONE)
    fun nothingSavedPhoneDark() = capture(darkTheme = true, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun nothingSavedPhoneLightLargestText() = capture(darkTheme = false, state = NOTHING_SAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun nothingSavedPhoneDarkLargestText() = capture(darkTheme = true, state = NOTHING_SAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun nothingSavedTabletLight() = capture(darkTheme = false, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = TABLET)
    fun nothingSavedTabletDark() = capture(darkTheme = true, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun nothingSavedTabletLightLargestText() = capture(darkTheme = false, state = NOTHING_SAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun nothingSavedTabletDarkLargestText() = capture(darkTheme = true, state = NOTHING_SAVED, fontScale = LARGEST)

    private fun capture(darkTheme: Boolean, state: TaskDetailUiState, fontScale: Float = 1f) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) {
                Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface)) {
                    TaskDetailScreen(state = state, onOpenOnWeb = {}, onDidScroll = {}, timeZone = UTC)
                }
            }
        }
        compose.onRoot().captureRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    private companion object {
        // Tall enough for the whole task, so nothing past the window's edge is left out of the image.
        const val PHONE = "w411dp-h1000dp-xxhdpi"
        const val TABLET = "w1280dp-h1000dp-xhdpi"
        const val GERMAN_PHONE = "de-w411dp-h1800dp-xxhdpi"
        const val GERMAN_TABLET = "de-w1280dp-h1600dp-xhdpi"
        const val LARGEST = 2f

        val UTC: TimeZone = TimeZone.getTimeZone("UTC")

        val TASK = Tasks.state()

        // Opened from a comment notification: the Comments card ringed, already scrolled to.
        val COMMENTS = Tasks.state(target = TaskTarget(Tasks.TASK_ID, Tasks.BOARD_ID, opensAtComments = true))

        // Opened from a review push whose review was decided, on a task since archived.
        val DECIDED = Tasks.state(
            task = Tasks.memberTable.copy(archived = true),
            target = TaskTarget(Tasks.TASK_ID, Tasks.BOARD_ID, reviewDecided = true)
        )

        val CAPTURED = Tasks.state(task = Tasks.captured)

        val LONG = Tasks.state(task = Tasks.longDescription)

        val GONE = TaskDetailUiState(target = TaskTarget(Tasks.TASK_ID, Tasks.BOARD_ID), gone = true)

        val OFFLINE = Tasks.state(online = false)
        val LOADING = TaskDetailUiState(target = TaskTarget(Tasks.TASK_ID, Tasks.BOARD_ID))
        val NOTHING_SAVED = LOADING.copy(online = false)
    }
}
