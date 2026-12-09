package com.stridelikeaboss.app.auth

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/**
 * Each other page on the Stride host, and the callback path on another host
 * or scheme, which the verified App Link must leave to the browser. Names stay
 * without spaces, which D8 rejects below API 30.
 */
@RunWith(Parameterized::class)
class OAuthCallbackOtherPagesTest(private val link: String) {
    @Test
    fun otherStridePagesDoNotOpenTheApp() {
        val context = ApplicationProvider.getApplicationContext<Context>()

        assertEquals(link, emptyList<String>(), OAuthCallbackHandlers.of(context, link))
    }

    companion object {
        @JvmStatic
        @Parameterized.Parameters
        fun cases(): List<String> = listOf(
            "https://www.stridelikeaboss.com/",
            "https://www.stridelikeaboss.com/oauth/callback/extra",
            "https://www.stridelikeaboss.com/oauth/authorize",
            "https://stridelikeaboss.com/oauth/callback",
            "http://www.stridelikeaboss.com/oauth/callback"
        )
    }
}
