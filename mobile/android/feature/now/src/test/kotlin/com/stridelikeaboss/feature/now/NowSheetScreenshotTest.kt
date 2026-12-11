package com.stridelikeaboss.feature.now

import android.view.View
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.testing.StrideRoborazzi
import java.time.Duration
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.util.ReflectionHelpers

/** Now's Reply and Attempt sheets in their states, in light and dark, on the phone and the tablet, at 100% and 200%. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class NowSheetScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = PHONE)
    fun replyLight() = capture(darkTheme = false, state = REPLY)

    @Test
    @Config(qualifiers = PHONE)
    fun replyDark() = capture(darkTheme = true, state = REPLY)

    @Test
    @Config(qualifiers = TABLET)
    fun replyLightTablet() = capture(darkTheme = false, state = REPLY)

    @Test
    @Config(qualifiers = TABLET)
    fun replyDarkTablet() = capture(darkTheme = true, state = REPLY)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun replyLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = REPLY)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun replyDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = REPLY)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun replyLightTabletLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = REPLY)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun replyDarkTabletLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = REPLY)

    @Test
    @Config(qualifiers = PHONE)
    fun replyOfflineLight() = capture(darkTheme = false, state = REPLY_OFFLINE)

    @Test
    @Config(qualifiers = PHONE)
    fun replyOfflineDark() = capture(darkTheme = true, state = REPLY_OFFLINE)

    @Test
    @Config(qualifiers = TABLET)
    fun replyOfflineLightTablet() = capture(darkTheme = false, state = REPLY_OFFLINE)

    @Test
    @Config(qualifiers = TABLET)
    fun replyOfflineDarkTablet() = capture(darkTheme = true, state = REPLY_OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun replyOfflineLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = REPLY_OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun replyOfflineDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = REPLY_OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun replyOfflineLightTabletLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = REPLY_OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun replyOfflineDarkTabletLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = REPLY_OFFLINE)

    @Test
    @Config(qualifiers = PHONE)
    fun attemptLight() = capture(darkTheme = false, state = ATTEMPT)

    @Test
    @Config(qualifiers = PHONE)
    fun attemptDark() = capture(darkTheme = true, state = ATTEMPT)

    @Test
    @Config(qualifiers = TABLET)
    fun attemptLightTablet() = capture(darkTheme = false, state = ATTEMPT)

    @Test
    @Config(qualifiers = TABLET)
    fun attemptDarkTablet() = capture(darkTheme = true, state = ATTEMPT)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun attemptLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = ATTEMPT)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun attemptDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = ATTEMPT)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun attemptLightTabletLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = ATTEMPT)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun attemptDarkTabletLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = ATTEMPT)

    @Test
    @Config(qualifiers = PHONE)
    fun attemptUnavailableLight() = capture(darkTheme = false, state = ATTEMPT_UNAVAILABLE)

    @Test
    @Config(qualifiers = PHONE)
    fun attemptUnavailableDark() = capture(darkTheme = true, state = ATTEMPT_UNAVAILABLE)

    @Test
    @Config(qualifiers = TABLET)
    fun attemptUnavailableLightTablet() = capture(darkTheme = false, state = ATTEMPT_UNAVAILABLE)

    @Test
    @Config(qualifiers = TABLET)
    fun attemptUnavailableDarkTablet() = capture(darkTheme = true, state = ATTEMPT_UNAVAILABLE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun attemptUnavailableLightLargestText() =
        capture(darkTheme = false, fontScale = LARGEST, state = ATTEMPT_UNAVAILABLE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun attemptUnavailableDarkLargestText() =
        capture(darkTheme = true, fontScale = LARGEST, state = ATTEMPT_UNAVAILABLE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun attemptUnavailableLightTabletLargestText() =
        capture(darkTheme = false, fontScale = LARGEST, state = ATTEMPT_UNAVAILABLE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun attemptUnavailableDarkTabletLargestText() =
        capture(darkTheme = true, fontScale = LARGEST, state = ATTEMPT_UNAVAILABLE)

    @Test
    @Config(qualifiers = PHONE)
    fun replySendingLight() = capture(darkTheme = false, state = REPLY_SENDING)

    @Test
    @Config(qualifiers = PHONE)
    fun replySendingDark() = capture(darkTheme = true, state = REPLY_SENDING)

    @Test
    @Config(qualifiers = TABLET)
    fun replySendingLightTablet() = capture(darkTheme = false, state = REPLY_SENDING)

    @Test
    @Config(qualifiers = TABLET)
    fun replySendingDarkTablet() = capture(darkTheme = true, state = REPLY_SENDING)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun replySendingLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = REPLY_SENDING)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun replySendingDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = REPLY_SENDING)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun replySendingLightTabletLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = REPLY_SENDING)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun replySendingDarkTabletLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = REPLY_SENDING)

    @Test
    @Config(qualifiers = PHONE)
    fun replyFailedLight() = capture(darkTheme = false, state = REPLY_FAILED)

    @Test
    @Config(qualifiers = PHONE)
    fun replyFailedDark() = capture(darkTheme = true, state = REPLY_FAILED)

    @Test
    @Config(qualifiers = TABLET)
    fun replyFailedLightTablet() = capture(darkTheme = false, state = REPLY_FAILED)

    @Test
    @Config(qualifiers = TABLET)
    fun replyFailedDarkTablet() = capture(darkTheme = true, state = REPLY_FAILED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun replyFailedLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = REPLY_FAILED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun replyFailedDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = REPLY_FAILED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun replyFailedLightTabletLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = REPLY_FAILED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun replyFailedDarkTabletLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = REPLY_FAILED)

    @Test
    @Config(qualifiers = PHONE)
    fun attemptLoadingLight() = capture(darkTheme = false, state = ATTEMPT_LOADING)

    @Test
    @Config(qualifiers = PHONE)
    fun attemptLoadingDark() = capture(darkTheme = true, state = ATTEMPT_LOADING)

    @Test
    @Config(qualifiers = TABLET)
    fun attemptLoadingLightTablet() = capture(darkTheme = false, state = ATTEMPT_LOADING)

    @Test
    @Config(qualifiers = TABLET)
    fun attemptLoadingDarkTablet() = capture(darkTheme = true, state = ATTEMPT_LOADING)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun attemptLoadingLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = ATTEMPT_LOADING)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun attemptLoadingDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = ATTEMPT_LOADING)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun attemptLoadingLightTabletLargestText() =
        capture(darkTheme = false, fontScale = LARGEST, state = ATTEMPT_LOADING)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun attemptLoadingDarkTabletLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = ATTEMPT_LOADING)

    @Test
    @Config(qualifiers = PHONE)
    fun attemptNotReportedLight() = capture(darkTheme = false, state = ATTEMPT_NOT_REPORTED)

    @Test
    @Config(qualifiers = PHONE)
    fun attemptNotReportedDark() = capture(darkTheme = true, state = ATTEMPT_NOT_REPORTED)

    @Test
    @Config(qualifiers = TABLET)
    fun attemptNotReportedLightTablet() = capture(darkTheme = false, state = ATTEMPT_NOT_REPORTED)

    @Test
    @Config(qualifiers = TABLET)
    fun attemptNotReportedDarkTablet() = capture(darkTheme = true, state = ATTEMPT_NOT_REPORTED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun attemptNotReportedLightLargestText() =
        capture(darkTheme = false, fontScale = LARGEST, state = ATTEMPT_NOT_REPORTED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun attemptNotReportedDarkLargestText() =
        capture(darkTheme = true, fontScale = LARGEST, state = ATTEMPT_NOT_REPORTED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun attemptNotReportedLightTabletLargestText() =
        capture(darkTheme = false, fontScale = LARGEST, state = ATTEMPT_NOT_REPORTED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun attemptNotReportedDarkTabletLargestText() =
        capture(darkTheme = true, fontScale = LARGEST, state = ATTEMPT_NOT_REPORTED)

    @OptIn(ExperimentalRoborazziApi::class)
    private fun capture(darkTheme: Boolean, fontScale: Float = 1f, state: NowUiState) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) { NowSheetHost(state, onDraft = {}, onSend = {}, onDismiss = {}) }
        }
        compose.waitForIdle()
        clearSheetFocus()
        captureScreenRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    /** Robolectric's sheet window gives the field a focus a phone does not; NowTest proves the phone's. */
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

        val SHEET = NowSheet.Reply(
            taskId = 2688,
            identifier = "W2688",
            title = "Convert invoice totals to board currency",
            draft = "Use the board's currency for every total, and keep the original amount in the tooltip."
        )
        val REPLY = NowUiState(sheet = SHEET)
        val REPLY_OFFLINE = NowUiState(online = false, sheet = SHEET)
        val ATTEMPT = NowUiState(sheet = NowSheet.Attempt(509, "G509", AttemptState.Shown(1, Duration.ofSeconds(48))))
        val ATTEMPT_UNAVAILABLE = NowUiState(sheet = NowSheet.Attempt(509, "G509", AttemptState.Unavailable))
        val REPLY_SENDING = NowUiState(sheet = SHEET.copy(sending = true))
        val REPLY_FAILED = NowUiState(sheet = SHEET.copy(problem = NowNotice.FAILED))
        val ATTEMPT_LOADING = NowUiState(sheet = NowSheet.Attempt(509, "G509", AttemptState.Loading))
        val ATTEMPT_NOT_REPORTED = NowUiState(sheet = NowSheet.Attempt(509, "G509", AttemptState.Shown(null, null)))
    }
}
