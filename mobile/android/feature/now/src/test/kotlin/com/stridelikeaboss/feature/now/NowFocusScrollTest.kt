package com.stridelikeaboss.feature.now

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.StrideTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** The Now list scrolling to a focused card, in a window too short to show it. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h500dp-xxhdpi")
class NowFocusScrollTest {
    @get:Rule
    val compose = createComposeRule()

    private var state by mutableStateOf(CARDS)
    private var shown = 0

    @Test
    fun `a focused card scrolls into view once`() {
        show()
        compose.onNodeWithText(LAST).assertDoesNotExist()

        state = CARDS.copy(focusedCardId = LAST_ID)

        compose.onNodeWithText(LAST).assertIsDisplayed()
        assertEquals(1, shown)
    }

    @Test
    fun `a focused card that comes with a later list scrolls into view then`() {
        state = CARDS.copy(cards = CARDS.cards.filterNot { card -> card.id == LAST_ID }, focusedCardId = LAST_ID)
        show()
        compose.waitForIdle()
        assertEquals(0, shown)

        state = CARDS.copy(focusedCardId = LAST_ID)

        compose.onNodeWithText(LAST).assertIsDisplayed()
        assertEquals(1, shown)
    }

    private fun show() {
        compose.setContent {
            StrideTheme {
                NowScreen(state, {}, { _, _ -> }, {}, {}, onFocusShown = { shown += 1 })
            }
        }
    }

    private companion object {
        val CARDS = NowUiState(
            cards = NowDecisions.all.map { decision -> NowCard.of(decision, NOW) },
            counts = NowDecisions.counts,
            fetchedAt = NOW,
            hasAnswer = true
        )
        val LAST_ID = NowDecisions.released.id
        val LAST = requireNotNull(NowDecisions.released.title)
    }
}
