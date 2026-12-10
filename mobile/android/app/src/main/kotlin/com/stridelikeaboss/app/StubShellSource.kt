package com.stridelikeaboss.app

import com.stridelikeaboss.core.network.ShellSummarySource

/**
 * A debug build's stub of the server the shell reads, the same fixtures the
 * stub sign-in answers from. A release build binds none.
 */
internal fun interface StubShellSource {
    /** The stub for the sign-in stub named [mode], or null when [mode] names none. */
    fun summary(mode: String?): ShellSummarySource?
}
