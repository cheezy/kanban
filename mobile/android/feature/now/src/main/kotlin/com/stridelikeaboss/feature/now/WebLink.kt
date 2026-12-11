package com.stridelikeaboss.feature.now

/**
 * A Stride page as Open on the web opens it: with `web=1` in its query, once,
 * which keeps the page in the browser rather than sending it back to the app.
 */
internal object WebLink {
    fun of(url: String): String {
        val end = url.indexOf('#').takeIf { at -> at >= 0 } ?: url.length
        val head = url.substring(0, end)
        val fragment = url.substring(end)
        val path = head.substringBefore('?')
        val kept = head.substringAfter('?', missingDelimiterValue = "")
            .split('&')
            .filter { pair -> pair.isNotEmpty() && pair.substringBefore('=') != MARKER_NAME }
        return path + "?" + (kept + MARKER).joinToString("&") + fragment
    }

    private const val MARKER_NAME = "web"
    private const val MARKER = "web=1"
}
