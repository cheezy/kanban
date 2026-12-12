package com.stridelikeaboss.feature.review

import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource

/**
 * A sentence the model chose, as a string resource and its arguments, so a
 * composable only reads it in the reader's language. An argument may itself
 * be a [ReviewText], read first; with no resource, [verbatim] is shown as is.
 */
@Immutable
internal data class ReviewText(
    val resource: Int?,
    val args: List<Any> = emptyList(),
    /** The count a plural resource is chosen by, or null for a plain string. */
    val quantity: Int? = null,
    val verbatim: String = ""
) {
    companion object {
        /** A value shown as it is, such as a server's text or a formatted number. */
        fun verbatim(text: String): ReviewText = ReviewText(resource = null, verbatim = text)
    }
}

/** [text] in the composition's language. */
@Composable
internal fun reviewString(text: ReviewText): String {
    val resource = text.resource ?: return text.verbatim
    val args = text.args.map { arg -> if (arg is ReviewText) reviewString(arg) else arg }.toTypedArray()
    return when (val quantity = text.quantity) {
        null -> stringResource(resource, *args)
        else -> pluralStringResource(resource, quantity, *args)
    }
}
