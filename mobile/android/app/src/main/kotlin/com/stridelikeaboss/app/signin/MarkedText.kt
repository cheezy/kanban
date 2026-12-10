package com.stridelikeaboss.app.signin

import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.withStyle

/**
 * A string's `**lead words**` drawn in [lead], without the markers: the
 * translations mark a point's first words that way, so each language puts
 * them where its word order needs them. A marker with no partner is dropped
 * and the words after it read plain.
 */
internal fun markedText(text: String, lead: SpanStyle): AnnotatedString {
    val parts = text.split(MARKER)
    val closed = parts.size % 2 == 1
    return buildAnnotatedString {
        parts.forEachIndexed { index, part ->
            val marked = index % 2 == 1 && (closed || index < parts.lastIndex)
            if (marked) withStyle(lead) { append(part) } else append(part)
        }
    }
}

private const val MARKER = "**"
