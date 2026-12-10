package com.stridelikeaboss.app.auth

import android.app.Application
import android.content.ComponentName
import android.content.Intent
import android.content.IntentFilter
import org.robolectric.Shadows.shadowOf

/**
 * Gives Robolectric's package manager a browser named [packageName]. It takes
 * any HTTPS page, or only [onlyHost]'s when one is given.
 */
internal fun Application.installBrowser(packageName: String, onlyHost: String? = null) {
    val component = ComponentName(packageName, "$packageName.Browser")
    val packages = shadowOf(packageManager)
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
