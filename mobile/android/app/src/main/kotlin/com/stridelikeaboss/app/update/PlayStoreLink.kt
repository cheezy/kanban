package com.stridelikeaboss.app.update

import java.net.URI
import java.net.URISyntaxException

/**
 * The page the Update Stride button opens. The server's `store_url` is used
 * only when it is this app's Google Play page over HTTPS; anything else
 * (another host, a user, a port, another scheme, another page or app, no
 * link at all) opens the app's own listing, so a 426 body cannot send the
 * user to a page of its choosing.
 */
internal object PlayStoreLink {
    const val OWN_LISTING: String = "https://play.google.com/store/apps/details?id=$APP_ID"

    fun link(storeUrl: String?): String = storeUrl?.takeIf(::isOwnPlayPage) ?: OWN_LISTING

    private fun isOwnPlayPage(url: String): Boolean {
        val uri = try {
            URI(url)
        } catch (_: URISyntaxException) {
            return false
        }
        return uri.scheme == "https" &&
            uri.rawAuthority == PLAY_HOST &&
            uri.rawPath == DETAILS_PATH &&
            ids(uri.rawQuery) == listOf(APP_ID)
    }

    /** Every `id` the query names, as sent: the page is the app's only when the one id is exactly its own. */
    private fun ids(rawQuery: String?): List<String> = rawQuery.orEmpty()
        .split('&')
        .filter { it.startsWith(ID_PARAM) }
        .map { it.removePrefix(ID_PARAM) }
}

private const val APP_ID = "com.stridelikeaboss.app"
private const val PLAY_HOST = "play.google.com"
private const val DETAILS_PATH = "/store/apps/details"
private const val ID_PARAM = "id="
