package com.stridelikeaboss.app.auth

import android.app.Application
import android.content.ComponentName
import android.content.Intent
import android.content.IntentFilter
import androidx.browser.customtabs.CustomTabsService
import org.robolectric.Shadows.shadowOf

/**
 * Gives Robolectric's package manager a browser named [packageName]. It takes
 * any HTTPS page, or only [onlyHost]'s when one is given, and offers Custom
 * Tabs when [customTabs] is true.
 */
internal fun Application.installBrowser(packageName: String, onlyHost: String? = null, customTabs: Boolean = false) {
    val component = ComponentName(packageName, "$packageName.Browser")
    val packages = shadowOf(packageManager)
    if (customTabs) {
        val service = ComponentName(packageName, "$packageName.CustomTabs")
        packages.addServiceIfNotPresent(service)
        packages.addIntentFilterForService(service, IntentFilter(CustomTabsService.ACTION_CUSTOM_TABS_CONNECTION))
    }
    packages.addActivityIfNotPresent(component)
    packages.addIntentFilterForActivity(
        component,
        IntentFilter(Intent.ACTION_VIEW).apply {
            addCategory(Intent.CATEGORY_DEFAULT)
            addCategory(Intent.CATEGORY_BROWSABLE)
            addDataScheme("https")
            if (onlyHost != null) addDataAuthority(onlyHost, null)
        }
    )
}
