package com.stridelikeaboss.core.auth

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.browser.customtabs.CustomTabsIntent
import net.openid.appauth.browser.AnyBrowserMatcher
import net.openid.appauth.browser.BrowserSelector

/** Shows the authorize page to the person, outside the app. */
public fun interface AuthorizeBrowser {
    /** Opens [url] from [activity]; false when nothing could open it. */
    public fun open(activity: Activity, url: String): Boolean
}

/**
 * Opens the authorize page in the person's browser, so it has their web
 * session, company sign-in and two-step check: in a Custom Tab where the
 * browser offers one, in the browser itself otherwise, and never in a WebView.
 * AppAuth picks the browser and nothing more; [OAuthAttempt] makes the PKCE
 * pair, the `state` and the URL, and [OAuthFlow] waits on the callback.
 *
 * The tab opens in the app's own task, so the callback activity's return to
 * the app closes it.
 */
public class AppAuthBrowser internal constructor(private val finder: BrowserFinder) : AuthorizeBrowser {
    public constructor() : this(AppAuthBrowserFinder)

    override fun open(activity: Activity, url: String): Boolean {
        val browser = finder.find(activity) ?: return false
        return try {
            activity.startActivity(AuthorizeIntent.of(browser, url))
            true
        } catch (_: ActivityNotFoundException) {
            false
        }
    }
}

/** A browser that can open the authorize page. */
internal data class Browser(val packageName: String, val customTab: Boolean)

internal fun interface BrowserFinder {
    /** The browser to use, or null when the device has none. */
    fun find(context: Context): Browser?
}

/** AppAuth's choice: the default browser first, as a Custom Tab when it offers them. */
internal object AppAuthBrowserFinder : BrowserFinder {
    override fun find(context: Context): Browser? = BrowserSelector.select(context, AnyBrowserMatcher.INSTANCE)
        ?.let { Browser(it.packageName, it.useCustomTab) }
}

internal object AuthorizeIntent {
    /**
     * Names the browser's package: an unnamed intent for a page on the Stride
     * host could be answered by another app that claims the host.
     */
    fun of(browser: Browser, url: String): Intent {
        val intent =
            if (browser.customTab) {
                CustomTabsIntent.Builder().build().intent
            } else {
                Intent(Intent.ACTION_VIEW).addCategory(Intent.CATEGORY_BROWSABLE)
            }
        return intent.setPackage(browser.packageName).setData(Uri.parse(url))
    }
}
