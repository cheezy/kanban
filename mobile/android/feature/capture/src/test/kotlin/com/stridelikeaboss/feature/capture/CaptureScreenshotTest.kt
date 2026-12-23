package com.stridelikeaboss.feature.capture

import android.view.View
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.stridelikeaboss.core.data.CaptureKind
import com.stridelikeaboss.core.data.CaptureResult
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.testing.StrideRoborazzi
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.util.ReflectionHelpers

/**
 * The New task sheet in its states, as AndroidCapture draws it, in light and
 * dark, on the phone and the tablet, at 100% and 200%.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class CaptureScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = PHONE)
    fun filledLight() = capture(darkTheme = false, state = FILLED)

    @Test
    @Config(qualifiers = PHONE)
    fun filledDark() = capture(darkTheme = true, state = FILLED)

    @Test
    @Config(qualifiers = TABLET)
    fun filledLightTablet() = capture(darkTheme = false, state = FILLED)

    @Test
    @Config(qualifiers = TABLET)
    fun filledDarkTablet() = capture(darkTheme = true, state = FILLED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun filledLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = FILLED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun filledDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = FILLED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun filledLightTabletLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = FILLED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun filledDarkTabletLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = FILLED)

    @Test
    @Config(qualifiers = PHONE)
    fun savedLight() = capture(darkTheme = false, state = SAVED)

    @Test
    @Config(qualifiers = PHONE)
    fun savedDark() = capture(darkTheme = true, state = SAVED)

    @Test
    @Config(qualifiers = TABLET)
    fun savedLightTablet() = capture(darkTheme = false, state = SAVED)

    @Test
    @Config(qualifiers = TABLET)
    fun savedDarkTablet() = capture(darkTheme = true, state = SAVED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun savedLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = SAVED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun savedDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = SAVED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun savedLightTabletLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = SAVED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun savedDarkTabletLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = SAVED)

    @Test
    @Config(qualifiers = PHONE)
    fun titleRefusedLight() = capture(darkTheme = false, state = TITLE_REFUSED)

    @Test
    @Config(qualifiers = PHONE)
    fun titleRefusedDark() = capture(darkTheme = true, state = TITLE_REFUSED)

    @Test
    @Config(qualifiers = TABLET)
    fun titleRefusedLightTablet() = capture(darkTheme = false, state = TITLE_REFUSED)

    @Test
    @Config(qualifiers = TABLET)
    fun titleRefusedDarkTablet() = capture(darkTheme = true, state = TITLE_REFUSED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun titleRefusedLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = TITLE_REFUSED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun titleRefusedDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = TITLE_REFUSED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun titleRefusedLightTabletLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = TITLE_REFUSED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun titleRefusedDarkTabletLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = TITLE_REFUSED)

    @Test
    @Config(qualifiers = PHONE)
    fun longestTitleLight() = capture(darkTheme = false, state = LONGEST_TITLE)

    @Test
    @Config(qualifiers = PHONE)
    fun longestTitleDark() = capture(darkTheme = true, state = LONGEST_TITLE)

    @Test
    @Config(qualifiers = TABLET)
    fun longestTitleLightTablet() = capture(darkTheme = false, state = LONGEST_TITLE)

    @Test
    @Config(qualifiers = TABLET)
    fun longestTitleDarkTablet() = capture(darkTheme = true, state = LONGEST_TITLE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun longestTitleLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = LONGEST_TITLE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun longestTitleDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = LONGEST_TITLE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun longestTitleLightTabletLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = LONGEST_TITLE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun longestTitleDarkTabletLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = LONGEST_TITLE)

    @Test
    @Config(qualifiers = PHONE)
    fun menuLight() = capture(darkTheme = false, state = MENU)

    @Test
    @Config(qualifiers = PHONE)
    fun menuDark() = capture(darkTheme = true, state = MENU)

    @Test
    @Config(qualifiers = TABLET)
    fun menuLightTablet() = capture(darkTheme = false, state = MENU)

    @Test
    @Config(qualifiers = TABLET)
    fun menuDarkTablet() = capture(darkTheme = true, state = MENU)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun menuLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = MENU)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun menuDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = MENU)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun menuLightTabletLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = MENU)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun menuDarkTabletLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = MENU)

    @Test
    @Config(qualifiers = PHONE)
    fun offlineLight() = capture(darkTheme = false, state = OFFLINE)

    @Test
    @Config(qualifiers = PHONE)
    fun offlineDark() = capture(darkTheme = true, state = OFFLINE)

    @Test
    @Config(qualifiers = TABLET)
    fun offlineLightTablet() = capture(darkTheme = false, state = OFFLINE)

    @Test
    @Config(qualifiers = TABLET)
    fun offlineDarkTablet() = capture(darkTheme = true, state = OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun offlineLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun offlineDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun offlineLightTabletLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun offlineDarkTabletLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = OFFLINE)

    @Test
    @Config(qualifiers = PHONE)
    fun unreachableLight() = capture(darkTheme = false, state = UNREACHABLE)

    @Test
    @Config(qualifiers = PHONE)
    fun unreachableDark() = capture(darkTheme = true, state = UNREACHABLE)

    @Test
    @Config(qualifiers = TABLET)
    fun unreachableLightTablet() = capture(darkTheme = false, state = UNREACHABLE)

    @Test
    @Config(qualifiers = TABLET)
    fun unreachableDarkTablet() = capture(darkTheme = true, state = UNREACHABLE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun unreachableLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = UNREACHABLE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun unreachableDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = UNREACHABLE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun unreachableLightTabletLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = UNREACHABLE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun unreachableDarkTabletLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = UNREACHABLE)

    @Test
    @Config(qualifiers = PHONE)
    fun noBoardsLight() = capture(darkTheme = false, state = NO_BOARDS)

    @Test
    @Config(qualifiers = PHONE)
    fun noBoardsDark() = capture(darkTheme = true, state = NO_BOARDS)

    @Test
    @Config(qualifiers = TABLET)
    fun noBoardsLightTablet() = capture(darkTheme = false, state = NO_BOARDS)

    @Test
    @Config(qualifiers = TABLET)
    fun noBoardsDarkTablet() = capture(darkTheme = true, state = NO_BOARDS)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun noBoardsLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = NO_BOARDS)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun noBoardsDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = NO_BOARDS)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun noBoardsLightTabletLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = NO_BOARDS)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun noBoardsDarkTabletLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = NO_BOARDS)

    @Test
    @Config(qualifiers = PHONE)
    fun nothingSavedLight() = capture(darkTheme = false, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = PHONE)
    fun nothingSavedDark() = capture(darkTheme = true, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = TABLET)
    fun nothingSavedLightTablet() = capture(darkTheme = false, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = TABLET)
    fun nothingSavedDarkTablet() = capture(darkTheme = true, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun nothingSavedLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun nothingSavedDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun nothingSavedLightTabletLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun nothingSavedDarkTabletLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = PHONE)
    fun loadingBoardsLight() = capture(darkTheme = false, state = LOADING_BOARDS)

    @Test
    @Config(qualifiers = PHONE)
    fun loadingBoardsDark() = capture(darkTheme = true, state = LOADING_BOARDS)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun loadingBoardsLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = LOADING_BOARDS)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun loadingBoardsDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = LOADING_BOARDS)

    @Test
    @Config(qualifiers = TABLET)
    fun loadingBoardsLightTablet() = capture(darkTheme = false, state = LOADING_BOARDS)

    @Test
    @Config(qualifiers = TABLET)
    fun loadingBoardsDarkTablet() = capture(darkTheme = true, state = LOADING_BOARDS)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun loadingBoardsLightTabletLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = LOADING_BOARDS)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun loadingBoardsDarkTabletLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = LOADING_BOARDS)

    @Test
    @Config(qualifiers = PHONE)
    fun savingLight() = capture(darkTheme = false, state = SAVING)

    @Test
    @Config(qualifiers = PHONE)
    fun savingDark() = capture(darkTheme = true, state = SAVING)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun savingLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = SAVING)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun savingDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = SAVING)

    @Test
    @Config(qualifiers = TABLET)
    fun savingLightTablet() = capture(darkTheme = false, state = SAVING)

    @Test
    @Config(qualifiers = TABLET)
    fun savingDarkTablet() = capture(darkTheme = true, state = SAVING)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun savingLightTabletLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = SAVING)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun savingDarkTabletLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = SAVING)

    @Test
    @Config(qualifiers = PHONE)
    fun failedLight() = capture(darkTheme = false, state = FAILED)

    @Test
    @Config(qualifiers = PHONE)
    fun failedDark() = capture(darkTheme = true, state = FAILED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun failedLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = FAILED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun failedDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = FAILED)

    @Test
    @Config(qualifiers = TABLET)
    fun failedLightTablet() = capture(darkTheme = false, state = FAILED)

    @Test
    @Config(qualifiers = TABLET)
    fun failedDarkTablet() = capture(darkTheme = true, state = FAILED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun failedLightTabletLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = FAILED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun failedDarkTabletLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = FAILED)

    @OptIn(ExperimentalRoborazziApi::class)
    private fun capture(darkTheme: Boolean, fontScale: Float = 1f, state: CaptureUiState) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent { StrideTheme(darkTheme = darkTheme) { CaptureSheet(state, NO_ACTIONS) } }
        compose.waitForIdle()
        clearSheetFocus()
        captureScreenRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    /** Robolectric's sheet window gives the title field a focus a phone does not. */
    private fun clearSheetFocus() {
        val global = ReflectionHelpers.callStaticMethod<Any>(
            Class.forName("android.view.WindowManagerGlobal"),
            "getInstance"
        )
        val roots = ReflectionHelpers.getField<List<View>>(global, "mViews")
        compose.runOnUiThread {
            for (root in roots) {
                root.findFocus()?.clearFocus()
            }
        }
        compose.waitForIdle()
    }

    private companion object {
        const val PHONE = "w411dp-h914dp-xxhdpi"
        const val TABLET = "w1280dp-h800dp-xhdpi"
        const val GERMAN_PHONE = "de-w411dp-h2000dp-xxhdpi"
        const val GERMAN_TABLET = "de-w1280dp-h2000dp-xhdpi"
        const val LARGEST = 2f

        val NO_ACTIONS = CaptureActions({}, {}, {}, {}, {}, {}, {}, {}, {}, {})

        val FILLED = Captures.state(
            title = "Ask legal about the export retention period",
            about = "They need the answer before the next release."
        )
        val SAVED = Captures.state().copy(saved = true, notice = CaptureNotice.saved(Captures.web.name))
        val TITLE_REFUSED = FILLED.copy(titleError = "should be at most 255 character(s)")
        val LONGEST_TITLE = Captures.state(
            title = Captures.longestTitle,
            about = "They need the answer before the next release.",
            kind = CaptureKind.DEFECT
        )
        val MENU = FILLED.copy(menuOpen = true)
        val OFFLINE = FILLED.copy(online = false)
        val UNREACHABLE = CaptureUiState(open = true, loadFailed = true)
        val NOTHING_SAVED = CaptureUiState(open = true, loadFailed = true, online = false)
        val NO_BOARDS = Captures.state(boards = emptyList(), chosen = null)
        val LOADING_BOARDS = CaptureUiState(open = true)
        val SAVING = FILLED.copy(saving = true)
        val FAILED = FILLED.copy(notice = CaptureNotice.of(CaptureResult.Failed))
    }
}
