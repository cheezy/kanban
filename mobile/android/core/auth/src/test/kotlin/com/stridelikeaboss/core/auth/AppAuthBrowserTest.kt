package com.stridelikeaboss.core.auth

import android.app.Activity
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
import org.robolectric.Robolectric
import org.robolectric.Shadows.shadowOf

@RunWith(AndroidJUnit4::class)
class AppAuthBrowserTest {
    private val activity: Activity = Robolectric.buildActivity(Activity::class.java).setup().get()
    private val started get() = shadowOf(activity).nextStartedActivity

    @Test
    fun `a browser with Custom Tabs gets the page as a tab, named by package`() {
        val opened = AppAuthBrowser { Browser(CHROME, customTab = true) }.open(activity, PAGE)

        val intent = started
        assertTrue(opened)
        assertEquals(Intent.ACTION_VIEW, intent.action)
        assertEquals(PAGE, intent.dataString)
        assertEquals(CHROME, intent.`package`)
        assertTrue("the intent asks for a Custom Tab", intent.hasExtra(CustomTabsIntent.EXTRA_SESSION))
        assertEquals("it opens in the app's own task", 0, intent.flags and Intent.FLAG_ACTIVITY_NEW_TASK)
    }

    @Test
    fun `a browser without Custom Tabs gets the page itself, named by package`() {
        val opened = AppAuthBrowser { Browser(FIREFOX, customTab = false) }.open(activity, PAGE)

        val intent = started
        assertTrue(opened)
        assertEquals(Intent.ACTION_VIEW, intent.action)
        assertEquals(PAGE, intent.dataString)
        assertEquals(FIREFOX, intent.`package`)
        assertTrue(intent.hasCategory(Intent.CATEGORY_BROWSABLE))
        assertFalse(intent.hasExtra(CustomTabsIntent.EXTRA_SESSION))
    }

    @Test
    fun `a device with no browser opens nothing`() {
        val opened = AppAuthBrowser { null }.open(activity, PAGE)

        assertFalse(opened)
        assertNull(started)
    }

    @Test
    fun `a browser that went before the page opened is no browser`() {
        // Robolectric then refuses an intent nothing answers, as a device does.
        shadowOf(ApplicationProvider.getApplicationContext<Application>()).checkActivities(true)

        val opened = AppAuthBrowser { Browser(CHROME, customTab = true) }.open(activity, PAGE)

        assertFalse(opened)
    }

    private companion object {
        const val PAGE = "https://www.stridelikeaboss.com/oauth/authorize?response_type=code&state=abc"
        const val CHROME = "com.android.chrome"
        const val FIREFOX = "org.mozilla.firefox"
    }
}
