package com.stridelikeaboss.app

import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.foundation.text.modifiers.TextAutoSizeLayoutScope
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.sp

/**
 * Draws a text at [largest], or as much smaller as it takes for no word to
 * break without a hyphen: at the largest text and display size "Boards" is
 * wider than its place in the bottom bar and no language hyphenates it.
 */
internal data class WholeWords(private val largest: TextUnit) : TextAutoSize {
    override fun TextAutoSizeLayoutScope.getFontSize(constraints: Constraints, text: AnnotatedString): TextUnit {
        var size = largest.value
        while (true) {
            val oneLine = performLayout(Constraints(), text, size.sp)
            // Tried last, since the last layout tried is the one drawn.
            val wrapped = performLayout(constraints, text, size.sp)
            if (size <= SMALLEST || !wrapped.breaksWord(oneLine)) return size.sp
            size -= STEP
        }
    }

    /**
     * A hyphen the system adds is not in the text: it only makes the line
     * wider than its letters are on [oneLine], by far more than the kerning
     * the two differ by.
     */
    private fun TextLayoutResult.breaksWord(oneLine: TextLayoutResult): Boolean {
        val text = layoutInput.text
        val kerning = oneLine.size.height * KERNING
        return (0 until lineCount - 1).any { line ->
            val end = getLineEnd(line)
            val letters = oneLine.getHorizontalPosition(end, usePrimaryDirection = true) -
                oneLine.getHorizontalPosition(getLineStart(line), usePrimaryDirection = true)
            text[end - 1].isLetter() && text[end].isLetter() &&
                getLineRight(line) - getLineLeft(line) <= letters + kerning
        }
    }

    private companion object {
        const val STEP = 0.5f
        const val SMALLEST = 8f
        const val KERNING = 0.1f
    }
}
