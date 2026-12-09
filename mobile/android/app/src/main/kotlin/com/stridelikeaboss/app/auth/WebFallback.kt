package com.stridelikeaboss.app.auth

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ResolveInfo
import android.net.Uri
import android.os.Build

/**
 * Opens a Stride page in a browser. The intent names the browser's package:
 * an intent filter cannot exclude `web=1`, so an unnamed VIEW intent for the
 * callback would come straight back to this app's verified App Link.
 */
internal object WebFallback {
    /** Any web page outside the Stride host, to ask which apps are browsers. */
    private const val PROBE_URL = "https://example.com/"

    /** The intent that opens [url] in a browser, or null when the device has none. */
    fun intent(context: Context, url: String): Intent? {
        val packageManager = context.packageManager
        val probe = browsable(Uri.parse(PROBE_URL))
        val candidates = packageManager.browsersFor(probe)
        val default = packageManager.defaultFor(probe)
        val browser = pickBrowser(candidates, default, context.packageName) ?: return null
        return browsable(Uri.parse(url))
            .setPackage(browser)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    }

    /** The default browser when it is one of the candidates, else the first; never this app. */
    fun pickBrowser(candidates: List<String>, default: String?, own: String): String? {
        val browsers = candidates.distinct().filter { it != own }
        return default?.takeIf { it in browsers } ?: browsers.firstOrNull()
    }

    private fun browsable(uri: Uri): Intent = Intent(Intent.ACTION_VIEW, uri).addCategory(Intent.CATEGORY_BROWSABLE)

    private fun PackageManager.browsersFor(intent: Intent): List<String> =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            queryIntentActivities(intent, PackageManager.ResolveInfoFlags.of(PackageManager.MATCH_ALL.toLong()))
        } else {
            @Suppress("DEPRECATION")
            queryIntentActivities(intent, PackageManager.MATCH_ALL)
        }.map { it.activityInfo.packageName }

    private fun PackageManager.defaultFor(intent: Intent): String? {
        val info: ResolveInfo? =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                resolveActivity(intent, PackageManager.ResolveInfoFlags.of(PackageManager.MATCH_DEFAULT_ONLY.toLong()))
            } else {
                @Suppress("DEPRECATION")
                resolveActivity(intent, PackageManager.MATCH_DEFAULT_ONLY)
            }
        return info?.activityInfo?.packageName
    }
}
