package com.stridelikeaboss.feature.now

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.testing.StrideRoborazzi
import com.stridelikeaboss.core.designsystem.testing.clearSheetFocus
import java.time.Duration
import java.util.TimeZone
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** Now and its Reply and Attempt sheets on a foldable's two displays, the inner one beside the rail. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class NowFoldableScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun cardsOuterLight() = capture(darkTheme = false, state = CARDS)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun cardsOuterDark() = capture(darkTheme = true, state = CARDS)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun cardsInnerLight() = capture(darkTheme = false, state = CARDS)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun cardsInnerDark() = capture(darkTheme = true, state = CARDS)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun cardsOuterLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = CARDS)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun cardsOuterDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = CARDS)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET)
    fun cardsInnerLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = CARDS)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET)
    fun cardsInnerDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = CARDS)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun replyOuterLight() = capture(darkTheme = false, state = REPLY)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun replyOuterDark() = capture(darkTheme = true, state = REPLY)

    @Test
    @Config(qualifiers = INNER_TABLET_SHEET)
    fun replyInnerLight() = capture(darkTheme = false, state = REPLY)

    @Test
    @Config(qualifiers = INNER_TABLET_SHEET)
    fun replyInnerDark() = capture(darkTheme = true, state = REPLY)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE_SHEET)
    fun replyOuterLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = REPLY)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE_SHEET)
    fun replyOuterDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = REPLY)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET_SHEET)
    fun replyInnerLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = REPLY)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET_SHEET)
    fun replyInnerDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = REPLY)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun attemptOuterLight() = capture(darkTheme = false, state = ATTEMPT)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun attemptOuterDark() = capture(darkTheme = true, state = ATTEMPT)

    @Test
    @Config(qualifiers = INNER_TABLET_SHEET)
    fun attemptInnerLight() = capture(darkTheme = false, state = ATTEMPT)

    @Test
    @Config(qualifiers = INNER_TABLET_SHEET)
    fun attemptInnerDark() = capture(darkTheme = true, state = ATTEMPT)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE_SHEET)
    fun attemptOuterLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = ATTEMPT)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE_SHEET)
    fun attemptOuterDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = ATTEMPT)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET_SHEET)
    fun attemptInnerLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = ATTEMPT)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET_SHEET)
    fun attemptInnerDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = ATTEMPT)

    @OptIn(ExperimentalRoborazziApi::class)
    private fun capture(darkTheme: Boolean, fontScale: Float = 1f, state: @Composable () -> Unit) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) {
                Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface)) { state() }
            }
        }
        compose.waitForIdle()
        compose.clearSheetFocus()
        captureScreenRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    private companion object {
        // The Pixel Fold's displays, the inner one less the 88 dp rail; at 200% tall enough for every card.
        const val OUTER_PHONE = "w411dp-h797dp-420dpi"
        const val INNER_TABLET = "w753dp-h701dp-420dpi"
        const val GERMAN_OUTER_PHONE = "de-w411dp-h3000dp-420dpi"
        const val GERMAN_INNER_TABLET = "de-w753dp-h2600dp-420dpi"

        // A sheet lies over the rail too, so its window is the whole display.
        const val INNER_TABLET_SHEET = "w841dp-h701dp-420dpi"
        const val GERMAN_OUTER_PHONE_SHEET = "de-w411dp-h1400dp-420dpi"
        const val GERMAN_INNER_TABLET_SHEET = "de-w841dp-h1200dp-420dpi"
        const val LARGEST = 2f

        val CARDS: @Composable () -> Unit = {
            NowScreen(
                state = NowUiState(
                    cards = NowDecisions.all.map { decision -> NowCard.of(decision, NOW) },
                    counts = NowDecisions.counts,
                    fetchedAt = NOW,
                    hasAnswer = true
                ),
                onFilter = {},
                onAction = { _, _ -> },
                onOpenBoard = {},
                onCloseNotice = {},
                timeZone = TimeZone.getTimeZone("UTC")
            )
        }
        val REPLY: @Composable () -> Unit = {
            Sheet(
                NowSheet.Reply(
                    taskId = 2688,
                    identifier = "W2688",
                    title = "Convert invoice totals to board currency",
                    draft = "Use the board's currency for every total, and keep the original amount in the tooltip."
                )
            )
        }
        val ATTEMPT: @Composable () -> Unit = {
            Sheet(NowSheet.Attempt(509, "G509", AttemptState.Shown(1, Duration.ofSeconds(48))))
        }

        @Composable
        fun Sheet(sheet: NowSheet) {
            NowSheetHost(NowUiState(sheet = sheet), onDraft = {}, onSend = {}, onDismiss = {})
        }
    }
}
