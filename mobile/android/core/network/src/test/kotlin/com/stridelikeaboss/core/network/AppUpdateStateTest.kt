package com.stridelikeaboss.core.network

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class AppUpdateStateTest {
    @Test
    fun `another status leaves the app accepted`() {
        val update = AppUpdateState { url -> "link:$url" }

        UpdateRequiredInterceptorTest.send(update, 400, """{"store_url":"https://play.google.com/x"}""")

        assertNull(update.required.value)
    }

    @Test
    fun `the first 426 is kept`() {
        val update = AppUpdateState { url -> "link:$url" }

        UpdateRequiredInterceptorTest.send(update, 426, """{"store_url":"first"}""")
        UpdateRequiredInterceptorTest.send(update, 426, """{"store_url":"second"}""")

        assertEquals(UpdateRequired("link:first"), update.required.value)
    }
}
