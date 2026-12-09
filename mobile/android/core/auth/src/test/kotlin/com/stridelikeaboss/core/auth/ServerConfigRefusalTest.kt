package com.stridelikeaboss.core.auth

import org.junit.Assert.assertThrows
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/** Each server URL [ServerConfig.parse] refuses, even in a debug build. */
@RunWith(Parameterized::class)
class ServerConfigRefusalTest(private val url: String) {
    @Test
    fun `the server URL is refused`() {
        assertThrows(url, IllegalArgumentException::class.java) { ServerConfig.parse(url, debugBuild = true) }
    }

    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun cases(): List<String> = listOf(
            "http://evil.example",
            "http://www.stridelikeaboss.com",
            "http://192.168.1.5:4000",
            "http://localhost:0",
            "http://10.0.2.2:65536",
            "https://www.stridelikeaboss.com:8443",
            "https://pat@www.stridelikeaboss.com",
            "https://@www.stridelikeaboss.com",
            "https://www.stridelikeaboss.com/boards",
            "https://www.stridelikeaboss.com?x=1",
            "https://www.stridelikeaboss.com#top",
            "ftp://www.stridelikeaboss.com",
            "www.stridelikeaboss.com",
            "https://",
            "not a url"
        )
    }
}
