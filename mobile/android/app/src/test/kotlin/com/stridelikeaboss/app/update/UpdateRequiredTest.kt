package com.stridelikeaboss.app.update

import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/** The page the Update Stride button opens for each `store_url` a 426 can carry. */
@RunWith(Parameterized::class)
class UpdateRequiredTest(private val storeUrl: String?, private val expected: String) {
    @Test
    fun `the link is store_url only when it is a Google Play page`() {
        assertEquals(expected, PlayStoreLink.link(storeUrl))
    }

    companion object {
        private const val PLAY = "https://play.google.com/store/apps/details?id=com.stridelikeaboss.app&hl=de"
        private const val OWN = "https://play.google.com/store/apps/details?id=com.stridelikeaboss.app"

        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun cases(): List<Array<Any?>> = listOf(
            arrayOf(PLAY, PLAY),
            arrayOf("https://play.google.com/store/apps/details?id=other", OWN),
            arrayOf("https://play.google.com/store/apps/details?id=com.stridelikeaboss.app.other", OWN),
            arrayOf("https://play.google.com/store/apps/details?hl=de", OWN),
            arrayOf("https://play.google.com/store/apps/details?id=other&id=com.stridelikeaboss.app", OWN),
            arrayOf("https://play.google.com/store/apps/details?id=com.stridelikeaboss.app&id=other", OWN),
            arrayOf("https://play.google.com/store/search?q=x&id=com.stridelikeaboss.app", OWN),
            arrayOf("https://play.google.com/store/apps/details/../dev?id=com.stridelikeaboss.app", OWN),
            arrayOf("http://play.google.com/store/apps/details?id=com.stridelikeaboss.app", OWN),
            arrayOf("https://play.google.com:443/store/apps/details?id=com.stridelikeaboss.app", OWN),
            arrayOf(null, OWN),
            arrayOf("", OWN),
            arrayOf("not a url", OWN),
            arrayOf("http://play.google.com/store/apps/details?id=x", OWN),
            arrayOf("https://apps.apple.com/app/stride/id1", OWN),
            arrayOf("https://play.google.com.evil.example/store", OWN),
            arrayOf("https://evil.example/play.google.com", OWN),
            arrayOf("https://user@play.google.com/store", OWN),
            arrayOf("https://play.google.com@evil.example/store", OWN),
            arrayOf("https://play.google.com:8443/store", OWN),
            arrayOf("https://PLAY.GOOGLE.COM/store", OWN),
            arrayOf("market://details?id=com.stridelikeaboss.app", OWN),
            arrayOf("javascript:alert(1)", OWN),
            arrayOf("intent://play.google.com/#Intent;scheme=https;end", OWN)
        )
    }
}
