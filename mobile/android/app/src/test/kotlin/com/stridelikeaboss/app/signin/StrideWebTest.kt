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

    @Test
    fun `a task opens on its board's task page on the web, kept on the web`() {
        assertEquals(
            "https://www.stridelikeaboss.com/boards/12/tasks/2701/edit?web=1",
            web.task(boardId = 12, taskId = 2701)
        )
    }

    @Test
    fun `a board opens on its own page on the web, kept on the web`() {
        assertEquals("https://www.stridelikeaboss.com/boards/12?web=1", web.board(12))
    }

    @Test
    fun `a goal opens on its board's goal page on the web, kept on the web`() {
        assertEquals(
            "https://www.stridelikeaboss.com/boards/12/goals/2684?web=1",
            web.goal(boardId = 12, goalId = 2684)
        )
    }

    @Test
    fun `a target opens on its own page on the web, kept on the web`() {
        assertEquals("https://www.stridelikeaboss.com/targets/31?web=1", web.target(31))
    }

    @Test
    fun `the person's devices open on their section of the web's settings`() {
        assertEquals("https://www.stridelikeaboss.com/users/settings?section=devices", web.devices)
    }

    @Test
    fun `the privacy policy opens on its public page`() {
        assertEquals("https://www.stridelikeaboss.com/privacy", web.privacyPolicy)
    }

    @Test
    fun `deleting the account opens on its section of the web's settings`() {
        assertEquals("https://www.stridelikeaboss.com/users/settings?section=danger_zone", web.deleteAccount)
    }
}
