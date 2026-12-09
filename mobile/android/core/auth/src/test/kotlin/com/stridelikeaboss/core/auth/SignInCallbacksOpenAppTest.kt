package com.stridelikeaboss.core.auth

import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/** Each link that is not a page on the Stride server, which opens the app instead of the web. */
@RunWith(Parameterized::class)
class SignInCallbacksOpenAppTest(private val link: String) {
    @Test
    fun `a link that is not a Stride page opens the app`() {
        val callbacks = SignInCallbacks(ServerConfig.parse("https://www.stridelikeaboss.com", debugBuild = false))

        assertEquals(CallbackRoute.OpenApp, callbacks.receive(link))
    }

    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun cases(): List<String> = listOf(
            "com.stridelikeaboss.app:/oauth/callback?code=abc",
            "https://evil.example/oauth/callback",
            "https://pat@www.stridelikeaboss.com/oauth/callback",
            "https://www.stridelikeaboss.com:8443/oauth/callback",
            "http://www.stridelikeaboss.com/oauth/callback"
        )
    }
}
