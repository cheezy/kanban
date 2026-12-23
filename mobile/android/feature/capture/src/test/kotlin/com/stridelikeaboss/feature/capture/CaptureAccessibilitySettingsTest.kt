package com.stridelikeaboss.feature.capture

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.height
import androidx.compose.ui.unit.width
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.testing.brokenWords
import com.stridelikeaboss.core.designsystem.testing.cutTexts
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** The New task sheet with the largest text and the largest display size, in the languages that wrap differently. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class CaptureAccessibilitySettingsTest {
    @get:Rule
    val compose = createComposeRule()

    private val pressed = mutableListOf<String>()

    @Test
    @Config(qualifiers = "de-$SMALLEST_WINDOW")
    fun `at the largest text and display size Cancel and Save stay in the window`() {
        show(FILLED)

        compose.onNodeWithTag(CaptureTags.CANCEL).assertIsDisplayed().performClick()
        compose.onNodeWithTag(CaptureTags.SAVE).assertIsDisplayed().performClick()

        assertEquals(listOf("dismiss", "save"), pressed)
    }

    @Test
    @Config(qualifiers = "de-$PHONE")
    fun `in German at the largest text the sheet is whole`() {
        show(FILLED)

        assertWhole()
    }

    @Test
    @Config(qualifiers = "ja-$PHONE")
    fun `in Japanese at the largest text the sheet is whole`() {
        show(FILLED)

        assertWhole()
    }

    @Test
    @Config(qualifiers = "de-$PHONE")
    fun `a board's long name wraps and leaves its chevron whole`() {
        val board = Captures.web.copy(name = "Kundendienst und Rechnungsstellung für Partner")
        show(Captures.state(boards = listOf(board), chosen = board.id))

        val row = compose.onNodeWithTag(CaptureTags.BOARD).getUnclippedBoundsInRoot()
        val chevron = compose.onNodeWithTag(CaptureTags.CHEVRON, useUnmergedTree = true).getUnclippedBoundsInRoot()
        assertEquals(chevron.height, chevron.width)
        assertTrue(chevron.right <= row.right - 16.dp)
        assertWhole()
    }

    @Test
    @Config(qualifiers = "w411dp-h914dp-xxhdpi")
    fun `at the default text a board's name and its chevron share the row's line`() {
        show(FILLED, fontScale = 1f)

        val name = compose.onNodeWithText(Captures.web.name, useUnmergedTree = true).getUnclippedBoundsInRoot()
        val chevron = compose.onNodeWithTag(CaptureTags.CHEVRON, useUnmergedTree = true).getUnclippedBoundsInRoot()
        assertEquals(12f, (chevron.left - name.right).value, 0.5f)
    }

    private fun show(state: CaptureUiState, fontScale: Float = 2f) {
        RuntimeEnvironment.setFontScale(fontScale)
        val actions = CaptureActions(
            openMenu = {},
            closeMenu = {},
            chooseBoard = {},
            chooseKind = {},
            typeTitle = {},
            typeAbout = {},
            save = { pressed += "save" },
            dismiss = { pressed += "dismiss" },
            closeNotice = {},
            reload = {}
        )
        compose.setContent { StrideTheme(darkTheme = false) { CaptureSheet(state, actions) } }
        compose.waitForIdle()
    }

    private fun assertWhole() {
        assertEquals(emptyList<String>(), compose.cutTexts())
        assertEquals(emptyList<String>(), compose.brokenWords())
    }

    private companion object {
        /** Tall enough that the whole sheet is composed. */
        const val PHONE = "w411dp-h3000dp-xxhdpi"

        /** The Pixel 7's width at its largest display size, in a short window. */
        const val SMALLEST_WINDOW = "w320dp-h480dp-xxhdpi"
        val FILLED = Captures.state(title = "Ask legal about the export retention period")
    }
}
