package com.stridelikeaboss.feature.now

import org.junit.Assert.assertEquals
import org.junit.Test

class WebLinkTest {
    @Test
    fun `a page with no query gets web=1 as its query`() {
        assertEquals(
            "https://www.stridelikeaboss.com/boards/7?web=1",
            WebLink.of("https://www.stridelikeaboss.com/boards/7")
        )
    }

    @Test
    fun `a page with a query keeps it and adds web=1 at its end`() {
        assertEquals(
            "https://www.stridelikeaboss.com/boards/7?tab=review&web=1",
            WebLink.of("https://www.stridelikeaboss.com/boards/7?tab=review")
        )
    }

    @Test
    fun `a page that already names web has it once, as web=1`() {
        assertEquals(
            "https://www.stridelikeaboss.com/boards/7?tab=review&web=1",
            WebLink.of("https://www.stridelikeaboss.com/boards/7?web=0&tab=review&web")
        )
    }

    @Test
    fun `a parameter that only starts with web is kept`() {
        assertEquals(
            "https://www.stridelikeaboss.com/boards/7?webhook=2&web=1",
            WebLink.of("https://www.stridelikeaboss.com/boards/7?webhook=2")
        )
    }

    @Test
    fun `the fragment stays after the query`() {
        assertEquals(
            "https://www.stridelikeaboss.com/boards/7/tasks/2701?web=1#comments",
            WebLink.of("https://www.stridelikeaboss.com/boards/7/tasks/2701#comments")
        )
    }
}
