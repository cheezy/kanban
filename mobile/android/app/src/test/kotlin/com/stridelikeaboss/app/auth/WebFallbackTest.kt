package com.stridelikeaboss.app.auth

import android.app.Application
import android.content.Intent
import androidx.browser.customtabs.CustomTabsIntent
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class WebFallbackTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()

    @Test
    fun `a page opened on the web opens in a Custom Tab of the named browser`() {
        app.installBrowser("org.example.browser", customTabs = true)

        val intent = requireNotNull(WebFallback.customTab(app, PAGE))

        assertEquals(Intent.ACTION_VIEW, intent.action)
        assertEquals(PAGE, intent.dataString)
        assertEquals("org.example.browser", intent.`package`)
        assertTrue(intent.hasCategory(Intent.CATEGORY_BROWSABLE))
        assertTrue(intent.hasExtra(CustomTabsIntent.EXTRA_SESSION))
    }

    @Test
    fun `a default browser with no Custom Tabs gives way to one that has them`() {
        app.installBrowser("org.example.plain")
        app.installBrowser("org.example.tabs", customTabs = true)
        assertEquals("org.example.plain", WebFallback.intent(app, PAGE)?.`package`)

        val intent = requireNotNull(WebFallback.customTab(app, PAGE))

        assertEquals("org.example.tabs", intent.`package`)
        assertTrue(intent.hasExtra(CustomTabsIntent.EXTRA_SESSION))
    }

    @Test
    fun `with no browser offering Custom Tabs the page opens in the browser`() {
        app.installBrowser("org.example.plain")

        val intent = requireNotNull(WebFallback.customTab(app, PAGE))

        assertEquals("org.example.plain", intent.`package`)
        assertEquals(PAGE, intent.dataString)
        assertFalse(intent.hasExtra(CustomTabsIntent.EXTRA_SESSION))
    }

    @Test
    fun `with no browser installed a Custom Tab opens nothing`() {
        assertNull(WebFallback.customTab(app, PAGE))
    }

    private companion object {
        const val PAGE = "https://www.stridelikeaboss.com/boards/7/tasks/2702?web=1"
    }
}
