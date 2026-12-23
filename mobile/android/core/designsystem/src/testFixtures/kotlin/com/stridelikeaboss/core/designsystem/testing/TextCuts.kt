package com.stridelikeaboss.core.designsystem.testing

import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.SemanticsNodeInteractionsProvider
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextMeasurer
import androidx.compose.ui.text.intl.LocaleList
import com.stridelikeaboss.core.designsystem.StrideFonts

/** The texts drawn cut off: taller or wider than their box, or ended with an ellipsis. A field lays out all of its text. */
public fun SemanticsNodeInteractionsProvider.cutTexts(): List<String> =
    drawnTexts().filter { text -> text.isCut() }.map { text -> text.layoutInput.text.text }

/** The words a line breaks in with no hyphen, each as its two halves with a bar between. */
public fun SemanticsNodeInteractionsProvider.brokenWords(): List<String> =
    drawnTexts().flatMap { text -> text.breaksInWords() }

private fun SemanticsNodeInteractionsProvider.drawnTexts(): List<TextLayoutResult> =
    onAllNodes(SemanticsMatcher.keyIsDefined(SemanticsActions.GetTextLayoutResult), useUnmergedTree = true)
        .fetchSemanticsNodes()
        .flatMap { node -> node.textLayouts() }

private fun SemanticsNode.textLayouts(): List<TextLayoutResult> {
    val layouts = mutableListOf<TextLayoutResult>()
    config.getOrNull(SemanticsActions.GetTextLayoutResult)?.action?.invoke(layouts)
    return layouts
}

/** `didOverflowWidth` is no help: a text's layout is as wide as the room it had, not as its words. */
private fun TextLayoutResult.isCut(): Boolean {
    val lines = 0 until lineCount
    if (lines.any { line -> isLineEllipsized(line) }) return !isFileName()
    return isCutBelow() || lines.any { line -> lineWidth(line) > size.width + 1 && !endsInHyphen(line) }
}

/** `didOverflowHeight` counts the pixel each line that mixes Latin and Japanese letters is rounded by as well. */
private fun TextLayoutResult.isCutBelow(): Boolean =
    multiParagraph.didExceedMaxLines || multiParagraph.height > size.height + lineCount

private fun TextLayoutResult.lineWidth(line: Int): Float = getLineRight(line) - getLineLeft(line)

/** The boards end a file's name or path with an ellipsis, and the screen shows the whole path elsewhere. */
private fun TextLayoutResult.isFileName(): Boolean =
    layoutInput.text.none { char -> char.isWhitespace() } && '.' in layoutInput.text

/** Code, which its font tells apart, breaks anywhere, and so does a name like `SignInView`. */
private fun TextLayoutResult.breaksInWords(): List<String> {
    if (layoutInput.style.fontFamily == StrideFonts.GeistMono) return emptyList()
    val text = layoutInput.text.text
    return (0 until lineCount - 1).mapNotNull { line ->
        val end = getLineEnd(line)
        val halves = "${text.lastWordOf(end)}|${text.firstWordOf(end)}"
        val isInWord = text[end - 1].isSpelled() && text[end].isSpelled()
        if (isInWord && !halves.isName() && !text.isPathAt(end) && !endsInHyphen(line)) halves else null
    }
}

/** A letter of a word. Japanese and Chinese, whose letters have no case, may break between any two. */
private fun Char.isSpelled(): Boolean = isLowerCase() || isUpperCase()

private fun String.isName(): Boolean = drop(1).any { char -> char.isUpperCase() }

/** Whether a line that ends at [end] breaks a file's name or path, as `lib/kanban/tasks.ex` is. */
private fun String.isPathAt(end: Int): Boolean {
    val before = substring(0, end).takeLastWhile { char -> !char.isWhitespace() }
    val after = substring(end).takeWhile { char -> !char.isWhitespace() }
    return (before + after).dropLast(1).any { char -> char == '/' || char == '.' }
}

/**
 * A hyphen the system adds is not in the text: it only makes the line wider
 * than its letters are. They are measured at the style's size, which a text
 * that sizes itself does not draw at, so the line is scaled by its own start.
 */
private fun TextLayoutResult.endsInHyphen(line: Int): Boolean {
    val start = getLineStart(line)
    val last = getLineEnd(line) - 1
    if (last <= start) return false
    val drawn = getHorizontalPosition(last, usePrimaryDirection = true) - getLineLeft(line)
    val scale = drawn / widthOf(start, last)
    val kerning = (getLineBottom(line) - getLineTop(line)) * KERNING
    return lineWidth(line) > widthOf(start, last + 1) * scale + kerning
}

private fun TextLayoutResult.widthOf(start: Int, end: Int): Float {
    val measurer = TextMeasurer(
        layoutInput.fontFamilyResolver,
        LocaleList.current,
        layoutInput.density,
        layoutInput.layoutDirection
    )
    val letters = measurer.measure(layoutInput.text.subSequence(start, end), layoutInput.style, softWrap = false)
    return letters.getLineRight(0) - letters.getLineLeft(0)
}

/** More of a line's height than the kerning before its last letter takes, and less than a hyphen does. */
private const val KERNING = 0.1f

private fun String.lastWordOf(end: Int): String = substring(0, end).takeLastWhile { char -> char.isLetter() }

private fun String.firstWordOf(start: Int): String = substring(start).takeWhile { char -> char.isLetter() }
