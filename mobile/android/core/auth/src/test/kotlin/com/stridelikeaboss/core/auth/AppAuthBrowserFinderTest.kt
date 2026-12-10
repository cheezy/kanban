package com.stridelikeaboss.core.auth

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.Signature
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf

/** AppAuth's own browser choice, over packages installed in Robolectric's package manager. */
@RunWith(AndroidJUnit4::class)
class AppAuthBrowserFinderTest {
    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val packages = shadowOf(context.packageManager)

    private fun installBrowser(packageName: String, customTabs: Boolean) {
        val activity = ComponentName(packageName, "$packageName.Main")
        packages.addActivityIfNotPresent(activity)
        packages.addIntentFilterForActivity(
            activity,
            IntentFilter(Intent.ACTION_VIEW).apply {
                addCategory(Intent.CATEGORY_DEFAULT)
                addCategory(Intent.CATEGORY_BROWSABLE)
                addDataScheme("http")
                addDataScheme("https")
            }
        )
        @Suppress("DEPRECATION")
        packages.getInternalMutablePackageInfo(packageName).signatures = arrayOf(Signature("00"))
        if (customTabs) {
            val service = ComponentName(packageName, "$packageName.Tabs")
            packages.addServiceIfNotPresent(service)
            packages.addIntentFilterForService(service, IntentFilter(CUSTOM_TABS_SERVICE))
        }
    }

    @Test
    fun `a browser that offers Custom Tabs is used as a tab`() {
        installBrowser(CHROME, customTabs = true)

        assertEquals(Browser(CHROME, customTab = true), AppAuthBrowserFinder.find(context))
    }

    @Test
    fun `a browser without Custom Tabs is used as a browser`() {
        installBrowser(FIREFOX, customTabs = false)

        assertEquals(Browser(FIREFOX, customTab = false), AppAuthBrowserFinder.find(context))
    }

    @Test
    fun `a device with no browser has none`() {
        assertNull(AppAuthBrowserFinder.find(context))
    }

    private companion object {
        const val CHROME = "com.android.chrome"
        const val FIREFOX = "org.mozilla.firefox"
        const val CUSTOM_TABS_SERVICE = "android.support.customtabs.action.CustomTabsService"
    }
}
