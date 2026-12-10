package com.stridelikeaboss.core.designsystem.component

import androidx.annotation.StringRes
import androidx.compose.runtime.Immutable
import androidx.compose.ui.graphics.Color
import com.stridelikeaboss.core.designsystem.R
import com.stridelikeaboss.core.designsystem.StrideColors
import java.text.NumberFormat
import java.util.Locale

/**
 * One line of a diff, as a [DiffLine] shows it. The spans are the server's
 * text, shown as sent: colour is the only style a span gets, so Markdown and
 * links in code stay plain characters.
 */
@Immutable
public data class DiffLineContent(
    val kind: DiffLineKind,
    val oldNumber: Int? = null,
    val newNumber: Int? = null,
    val spans: List<HighlightedSpan>
) {
    /** A removed line is numbered in the old file, every other line in the new one. */
    internal val shownNumber: Int?
        get() = if (kind == DiffLineKind.Removed) oldNumber ?: newNumber else newNumber ?: oldNumber

    internal val text: String
        get() = spans.joinToString(separator = "") { span -> span.text }

    /** The line number in [locale]'s digits, never grouped ("1203", not "1,203"). */
    internal fun number(locale: Locale): String? = shownNumber?.let { number ->
        NumberFormat.getIntegerInstance(locale).apply { isGroupingUsed = false }.format(number)
    }
}

/** A run of a diff line's text with the class the server's highlighter gave it. */
@Immutable
public data class HighlightedSpan(val text: String, val kind: HighlightClass = HighlightClass.Plain)

/** What a diff line is. The API sends `add`, `del`, `ctx` or `hunk`; anything else is context. */
public enum class DiffLineKind(internal val marker: String, @param:StringRes internal val reading: Int) {
    Added("+", R.string.diff_line_added),
    Removed("−", R.string.diff_line_removed),
    Context(" ", R.string.diff_line_unchanged),
    Hunk(" ", R.string.diff_line_unchanged);

    internal fun background(colors: StrideColors): Color? = when (this) {
        Added -> colors.stDoneSoft
        Removed -> colors.stBlockedSoft
        Context -> null
        Hunk -> colors.surfaceSunken
    }

    /** The number's ink: ink-3 where the design has ink-4, whose 3:1 is too faint for a number read on its own. */
    internal fun numberInk(colors: StrideColors): Color = when (this) {
        Added -> colors.stDone
        Removed -> colors.stBlocked
        Context, Hunk -> colors.ink3
    }

    internal fun textInk(colors: StrideColors): Color = when (this) {
        Added -> colors.ink
        Removed, Context -> colors.ink2
        Hunk -> colors.ink3
    }

    public companion object {
        public fun fromApi(kind: String?): DiffLineKind = when (kind) {
            "add" -> Added
            "del" -> Removed
            "hunk" -> Hunk
            else -> Context
        }
    }
}

/**
 * The class the server's highlighter gives a span, drawn in a status or label
 * token (the design's `tok-k`, `tok-f`, `tok-s` and `tok-a`, and the iOS
 * app's comment, module, number and operator); plain text and any class the
 * app does not know take the line's own ink.
 */
public enum class HighlightClass {
    Keyword,
    Function,
    StringLiteral,
    Atom,
    Comment,
    Module,
    NumberLiteral,
    Operator,
    Plain;

    internal fun ink(colors: StrideColors): Color? = when (this) {
        Keyword -> colors.stReview
        Function -> colors.stReady
        StringLiteral -> colors.stDone
        Atom -> colors.strideOrangeInk
        Comment -> colors.ink3
        Module -> colors.labelTeal
        NumberLiteral -> colors.labelOrange
        Operator -> colors.ink2
        Plain -> null
    }

    public companion object {
        public fun fromApi(className: String?): HighlightClass = when (className) {
            "keyword" -> Keyword
            "function" -> Function
            "string" -> StringLiteral
            "atom" -> Atom
            "comment" -> Comment
            "module" -> Module
            "number" -> NumberLiteral
            "operator" -> Operator
            else -> Plain
        }
    }
}
