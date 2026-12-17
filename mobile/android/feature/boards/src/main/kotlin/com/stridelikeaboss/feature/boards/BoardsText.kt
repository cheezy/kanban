package com.stridelikeaboss.feature.boards

import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource

/**
 * A sentence the Boards model chose, as a string resource and its arguments,
 * which may be sentences themselves; or, with no resource, a server value
 * such as a workspace's name, shown as it came.
 */
@Immutable
internal data class BoardsText(
    val resource: Int?,
    val args: List<Any> = emptyList(),
    /** The count a plural resource is chosen by, or null for a plain string. */
    val quantity: Int? = null,
    /** The text itself, when [resource] is null. */
    val verbatim: String = ""
) {
    companion object {
        fun verbatim(text: String): BoardsText = BoardsText(resource = null, verbatim = text)

        fun plural(resource: Int, count: Int): BoardsText = BoardsText(resource, listOf(count), quantity = count)
    }
}

/** [text] in the composition's language, its sentence arguments read first. */
@Composable
internal fun boardsString(text: BoardsText): String {
    val resource = text.resource ?: return text.verbatim
    val args = text.args.map { arg -> if (arg is BoardsText) boardsString(arg) else arg }.toTypedArray()
    return when (val quantity = text.quantity) {
        null -> stringResource(resource, *args)
        else -> pluralStringResource(resource, quantity, *args)
    }
}
