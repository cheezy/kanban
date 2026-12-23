package com.stridelikeaboss.app

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.width
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ProvideTextStyle
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextMeasurer
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.testing.brokenWords
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** A destination's name in the bottom bar: smaller only when a word would break without a hyphen. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w320dp-h914dp-xxhdpi")
class WholeWordsTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun `at the default text a name keeps the board's 12 sp`() {
        show(DesignR.string.tab_boards, WIDE, fontScale = 1f)

        assertDrawnAt(12.sp)
    }

    @Test
    fun `at the largest text a name that fits keeps its size`() {
        show(DesignR.string.tab_boards, WIDE, fontScale = 2f)

        assertDrawnAt(12.sp)
    }

    @Test
    fun `at the largest text a name wider than its place shrinks until its word is whole`() {
        show(DesignR.string.tab_boards, NARROW, fontScale = 2f)

        assertEquals(1, label().lineCount)
        assertTrue(label().firstLetter() < label().firstLetterAt(12.sp))
        assertTrue(label().firstLetter() > label().firstLetterAt(8.sp))
    }

    @Test
    @Config(qualifiers = "de-w320dp-h914dp-xxhdpi")
    fun `a German name that breaks with a hyphen keeps its size`() {
        show(DesignR.string.tab_review, NARROW, fontScale = 2f)

        assertTrue(label().lineCount > 1)
        assertDrawnAt(12.sp)
        assertEquals(emptyList<String>(), compose.brokenWords())
    }

    @Test
    fun `a name shrinks no further than 8 sp`() {
        show(DesignR.string.tab_boards, 8.dp, fontScale = 2f)

        assertDrawnAt(8.sp)
    }

    /** A label that sizes itself keeps the style's size in its layout, so its first letter is measured. */
    private fun assertDrawnAt(size: TextUnit) = assertEquals(label().firstLetterAt(size), label().firstLetter(), 1f)

    private fun TextLayoutResult.firstLetter(): Float = getBoundingBox(0).width

    private fun TextLayoutResult.firstLetterAt(size: TextUnit): Float = TextMeasurer(
        layoutInput.fontFamilyResolver,
        layoutInput.density,
        layoutInput.layoutDirection
    ).measure(layoutInput.text, layoutInput.style.copy(fontSize = size)).getBoundingBox(0).width

    private fun label(): TextLayoutResult {
        val layouts = mutableListOf<TextLayoutResult>()
        compose.onNode(SemanticsMatcher.keyIsDefined(SemanticsActions.GetTextLayoutResult))
            .fetchSemanticsNode()
            .config[SemanticsActions.GetTextLayoutResult]
            .action
            ?.invoke(layouts)
        return layouts.single()
    }

    private fun show(name: Int, width: Dp, fontScale: Float) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent {
            StrideTheme(darkTheme = false) {
                ProvideTextStyle(MaterialTheme.typography.labelMedium) {
                    Box(Modifier.width(width)) { DestinationLabel(name, selected = true) }
                }
            }
        }
        compose.waitForIdle()
    }

    private companion object {
        val WIDE = 200.dp

        /** A quarter of the Pixel 7's width at its largest display size, less some padding. */
        val NARROW = 72.dp
    }
}
