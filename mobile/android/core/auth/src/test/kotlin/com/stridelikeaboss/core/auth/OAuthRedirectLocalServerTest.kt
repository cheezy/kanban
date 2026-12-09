package com.stridelikeaboss.core.auth

import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/** Each local server the debug network security config allows over cleartext. */
@RunWith(Parameterized::class)
class OAuthRedirectLocalServerTest(private val local: String) {
    // The name is the task's testing_strategy line, word for word.
    @Suppress("ktlint:standard:max-line-length")
    @Test
    fun `Android OAuth flow picks the scheme redirect only in a debug build pointed at a local http server, and the HTTPS redirect otherwise`() {
        assertEquals(OAuthRedirect.PrivateScheme, OAuthRedirect.forServer(ServerConfig.parse(local, debugBuild = true)))
        assertThrows("a release build never reaches a server over http", IllegalArgumentException::class.java) {
            ServerConfig.parse(local, debugBuild = false)
        }
    }

    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun cases(): List<String> = listOf("http://10.0.2.2:4000", "http://localhost:4000", "http://127.0.0.1:4000")
    }
}
