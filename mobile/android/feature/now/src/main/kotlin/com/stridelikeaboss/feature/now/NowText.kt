package com.stridelikeaboss.feature.now

import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource

/**
 * A sentence the model chose, as a string resource and its arguments, so a
 * composable only reads it in the reader's language.
 */
@Immutable
internal data class NowText(
    val resource: Int,
    val args: List<Any> = emptyList(),
    /** The count a plural resource is chosen by, or null for a plain string. */
    val quantity: Int? = null,
    /** The part of the sentence a card draws in the darker ink. */
    val emphasis: String? = null
)

/** [text] in the composition's language. */
@Composable
internal fun nowString(text: NowText): String {
    val args = text.args.toTypedArray()
    return when (val quantity = text.quantity) {
        null -> stringResource(text.resource, *args)
        else -> pluralStringResource(text.resource, quantity, *args)
    }
}
