package com.stridelikeaboss.core.auth

import java.net.URI
import java.net.URISyntaxException

/**
 * The Stride server the app signs in to. The app module reads it from its
 * BuildConfig: a release build always uses the hosted server over HTTPS, and
 * only a debug build may point at a local development server over cleartext,
 * which only the debug network security config allows.
 */
public class ServerConfig private constructor(
    internal val scheme: String,
    internal val host: String,
    internal val port: Int
) {
    /** The scheme, host and any port, with no trailing slash: the API client's base URL (W2828). */
    public val origin: String
        get() = if (port == NO_PORT) "$scheme://$host" else "$scheme://$host:$port"

    /** True for a cleartext server on one of the hosts the debug network security config allows. */
    internal val isLocalHttp: Boolean
        get() = scheme == "http" && host in LOCAL_HOSTS

    public companion object {
        /** The hosts `app/src/debug/res/xml/network_security_config.xml` allows over cleartext. */
        internal val LOCAL_HOSTS: Set<String> = setOf("localhost", "127.0.0.1", "10.0.2.2")

        private const val NO_PORT = -1
        private const val MAX_PORT = 65535

        /**
         * Reads a server URL: `https://host`, or `http://host[:port]` for a
         * local host in a debug build only, with a port from 1 to 65535. A
         * user, a path other than `/`, a query or a fragment is refused, as is
         * an explicit port on an HTTPS server. The debug build's Gradle check of
         * `stride.serverUrl` (app/build.gradle.kts) applies the same rules.
         */
        public fun parse(url: String, debugBuild: Boolean): ServerConfig {
            val uri =
                try {
                    URI(url)
                } catch (e: URISyntaxException) {
                    throw IllegalArgumentException("The server URL is not a URL.", e)
                }
            val host = uri.host
            require(host != null && uri.rawAuthority != null) { "The server URL has no host." }
            require(uri.rawUserInfo == null && !uri.rawAuthority.contains('@')) { "The server URL has a user." }
            require(uri.rawPath.isNullOrEmpty() || uri.rawPath == "/") { "The server URL has a path." }
            require(uri.rawQuery == null && uri.rawFragment == null) { "The server URL has a query or a fragment." }
            when (uri.scheme) {
                "https" -> require(uri.port == NO_PORT) { "An HTTPS server URL takes no port." }

                "http" -> {
                    require(debugBuild && host in LOCAL_HOSTS) { "Only a debug build uses local http." }
                    require(uri.port == NO_PORT || uri.port in 1..MAX_PORT) { "The server URL's port is out of range." }
                }

                else -> throw IllegalArgumentException("The server URL must be https, or http for a local server.")
            }
            return ServerConfig(uri.scheme, host, uri.port)
        }
    }
}
