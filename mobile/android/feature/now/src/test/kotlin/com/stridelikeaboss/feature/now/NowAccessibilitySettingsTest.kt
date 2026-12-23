package com.stridelikeaboss.feature.now

import androidx.compose.runtime.Composable
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.testing.BoldText
import com.stridelikeaboss.core.designsystem.testing.brokenWords
import com.stridelikeaboss.core.designsystem.testing.cutTexts
import java.time.Duration
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * Now, its Reply sheet and its failed attempt's sheet with the largest text,
 * the largest display size and Bold text: no text is cut off, no word breaks
 * without a hyphen, and a sheet keeps its buttons in the window.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class NowAccessibilitySettingsTest {
    @get:Rule
    val compose = createComposeRule()

    private val pressed = mutableListOf<String>()

    @Test
    @Config(qualifiers = "de-$PHONE")
    fun `Now in German at the largest text is whole, a quote's avatar too`() {
        largestText()
        show { Now() }

        assertWhole()
    }

    @Test
    @Config(qualifiers = "ja-$PHONE")
    fun `Now in Japanese at the largest text is whole`() {
        largestText()
        show { Now() }

        assertWhole()
    }

    @Test
    @Config(qualifiers = "de-$LARGEST_DISPLAY")
    fun `Now in German at the largest text and display size is whole`() {
        largestText()
        show { Now() }

        assertWhole()
    }

    @Test
    @Config(qualifiers = "de-$PHONE")
    fun `Now in German with bold text at the largest text is whole`() {
        largestText()
        show { BoldText { Now() } }

        assertWhole()
    }

    @Test
    @Config(qualifiers = "de-$SMALLEST_WINDOW")
    fun `Reply at the largest text and display size keeps Cancel and Send in the window`() {
        largestText()
        show { Sheet(REPLY) }

        compose.onNodeWithText("Abbrechen").assertIsDisplayed().performClick()
        compose.onNodeWithText("Senden").assertIsDisplayed().performClick()

        assertEquals(listOf("cancel", "send"), pressed)
        assertWhole()
    }

    @Test
    @Config(qualifiers = "de-$SMALLEST_WINDOW")
    fun `a failed attempt at the largest text and display size keeps Close in the window`() {
        largestText()
        show { Sheet(NowSheet.Attempt(509, "G509", AttemptState.Shown(1, Duration.ofSeconds(48)))) }

        compose.onNodeWithText("Schließen").assertIsDisplayed().performClick()

        assertEquals(listOf("cancel"), pressed)
        assertWhole()
    }

    @Composable
    private fun Now() {
        NowScreen(CARDS, {}, { _, _ -> }, {}, {}, timeZone = TimeZone.getTimeZone("UTC"))
    }

    @Composable
    private fun Sheet(sheet: NowSheet) {
        NowSheetHost(
            state = NowUiState(sheet = sheet),
            onDraft = {},
            onSend = { pressed += "send" },
            onDismiss = { pressed += "cancel" }
        )
    }

    private fun largestText() = RuntimeEnvironment.setFontScale(2f)

    private fun show(content: @Composable () -> Unit) {
        compose.setContent { StrideTheme(darkTheme = false) { content() } }
        compose.waitForIdle()
    }

    private fun assertWhole() {
        assertEquals(emptyList<String>(), compose.cutTexts())
        assertEquals(emptyList<String>(), compose.brokenWords())
    }

    private companion object {
        /** Tall enough that every card is composed. */
        const val PHONE = "w411dp-h9000dp-xxhdpi"

        /** The Pixel 7's width at its largest display size. */
        const val LARGEST_DISPLAY = "w320dp-h12000dp-xxhdpi"
        const val SMALLEST_WINDOW = "w320dp-h480dp-xxhdpi"
        val REPLY = NowSheet.Reply(
            taskId = 2688,
            identifier = "W2688",
            title = "Convert invoice totals to board currency",
            draft = "Board currency, please."
        )
        val CARDS = NowUiState(
            cards = NowDecisions.all.map { decision -> NowCard.of(decision, NOW) },
            counts = NowDecisions.counts,
            fetchedAt = NOW,
            hasAnswer = true
        )
    }
}
