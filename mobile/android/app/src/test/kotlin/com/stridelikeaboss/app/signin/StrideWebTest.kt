package com.stridelikeaboss.app.signin

import com.stridelikeaboss.core.auth.ServerConfig
import org.junit.Assert.assertEquals
import org.junit.Test

/** The web pages the app opens, on the server the build signs in to. */
class StrideWebTest {
    private val web = StrideWeb(ServerConfig.parse("https://www.stridelikeaboss.com", debugBuild = false))

    @Test
    fun `a review opens on the web's Review page for its task, kept on the web`() {
        assertEquals("https://www.stridelikeaboss.com/review?task=2701&web=1", web.review(2701))
    }

    @Test
    fun `the review page follows the server the build signs in to`() {
        val local = StrideWeb(ServerConfig.parse("http://10.0.2.2:4000", debugBuild = true))

        assertEquals("http://10.0.2.2:4000/review?task=7&web=1", local.review(7))
    }
}
