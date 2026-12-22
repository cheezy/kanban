package com.stridelikeaboss.app.route

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.activity.ComponentActivity
import com.stridelikeaboss.app.MainActivity
import com.stridelikeaboss.app.auth.WebFallback

/**
 * Receives an App Link to a Stride page. It has no screen: it hands a page the
 * app shows to [MainActivity] and any other to the browser, and finishes. It
 * is not MainActivity's own filter because Android may start a link's activity
 * inside the task of the app that held the link.
 */
internal class LinkActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        startActivity(LinkNavigation.next(this, intent))
        finish()
    }
}

/** Where a link goes. */
internal object LinkNavigation {
    /**
     * The browser, by name, for a page the app has no screen for, so the link
     * never comes back here; else the app, with the link when it is a page of
     * the site and the tap is new. Only the link goes on, never [link]'s extras.
     */
    fun next(context: Context, link: Intent): Intent {
        val page = link.dataString.takeUnless { link.isFromRecents }
        val route = page?.let(RouteTable::route)
        val browser = (route as? Route.Web)?.let { web -> WebFallback.intent(context, web.url) }
        return browser ?: app(context, page.takeUnless { route == null || route is Route.Web })
    }

    private fun app(context: Context, page: String?): Intent = Intent(context, MainActivity::class.java)
        .setData(page?.let(Uri::parse))
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
}

/** Whether Android brought an old intent back from Recents, whose tap was long ago. */
internal val Intent.isFromRecents: Boolean get() = flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
