package com.stridelikeaboss.core.auth

/**
 * Where the authorize page sends the code back. The server binds a code to the
 * redirect it was issued for, so one attempt picks one redirect and sends it
 * at the authorize page and again at the token exchange.
 */
internal sealed class OAuthRedirect {
    /** The value sent as `redirect_uri`. */
    abstract val uri: String
    internal abstract val scheme: String

    /** The host the callback must name, or null for the private-use scheme, which has none. */
    internal abstract val host: String?
    internal val path: String get() = PATH

    /**
     * The claimed HTTPS callback, `https://<server host>/oauth/callback`. Only
     * this app receives it once Android has verified the App Link against the
     * server's assetlinks.json.
     */
    data class ClaimedHttps(override val host: String) : OAuthRedirect() {
        override val scheme: String get() = "https"
        override val uri: String get() = "https://$host$PATH"
    }

    /**
     * The private-use scheme, `com.stridelikeaboss.app:/oauth/callback`. Only
     * the debug build registers it, for a local server, where an App Link
     * cannot verify and the server builds its HTTPS redirect from a local URL.
     */
    data object PrivateScheme : OAuthRedirect() {
        override val scheme: String get() = APP_SCHEME
        override val host: String? get() = null
        override val uri: String get() = "$APP_SCHEME:$PATH"
    }

    companion object {
        internal const val PATH = "/oauth/callback"

        /** The app's id, which the server accepts as the private-use redirect scheme. */
        internal const val APP_SCHEME = "com.stridelikeaboss.app"

        /**
         * The scheme only for a local http server, which [ServerConfig.parse]
         * allows in a debug build alone; every other server, the review app or
         * production in a debug build included, uses the claimed HTTPS callback.
         */
        internal fun forServer(server: ServerConfig): OAuthRedirect =
            if (server.isLocalHttp) PrivateScheme else ClaimedHttps(server.host)
    }
}
