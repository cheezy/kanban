package com.stridelikeaboss.feature.capture

import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.ui.res.stringResource

/**
 * A sentence the New task model chose, as a string resource and its
 * arguments; or, with no resource, a server value such as a board's name or
 * the server's reason a title was refused, shown as it came.
 */
@Immutable
internal data class CaptureText(
    val resource: Int?,
    val args: List<Any> = emptyList(),
    /** The text itself, when [resource] is null. */
    val verbatim: String = ""
) {
    companion object {
        fun verbatim(text: String): CaptureText = CaptureText(resource = null, verbatim = text)
    }
}

/** [text] in the composition's language. */
@Composable
internal fun captureString(text: CaptureText): String {
    val resource = text.resource ?: return text.verbatim
    return stringResource(resource, *text.args.toTypedArray())
}
