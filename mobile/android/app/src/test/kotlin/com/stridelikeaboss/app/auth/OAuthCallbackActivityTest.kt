package com.stridelikeaboss.app.auth

import android.app.Application
import android.content.ComponentName
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ActivityInfo
import android.net.Uri
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.app.MainActivity
import com.stridelikeaboss.core.auth.AuthorizeDevice
import com.stridelikeaboss.core.auth.CallbackResult
import com.stridelikeaboss.core.auth.CallbackRoute
import com.stridelikeaboss.core.auth.DeviceClass
import com.stridelikeaboss.core.auth.OAuthAttempt
import com.stridelikeaboss.core.auth.ServerConfig
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.Shadows.shadowOf

@RunWith(AndroidJUnit4::class)
class OAuthCallbackActivityTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()

    private fun installBrowser(packageName: String) {
        val component = ComponentName(packageName, "$packageName.Browser")
        val packageManager = shadowOf(app.packageManager)
        packageManager.addActivityIfNotPresent(component)
        packageManager.addIntentFilterForActivity(
            component,
            IntentFilter(Intent.ACTION_VIEW).apply {
                addCategory(Intent.CATEGORY_DEFAULT)
                addCategory(Intent.CATEGORY_BROWSABLE)
                addDataScheme("https")
            }
        )
    }

    private fun deliver(callback: String) = Robolectric
        .buildActivity(OAuthCallbackActivity::class.java, Intent(Intent.ACTION_VIEW, Uri.parse(callback)))
        .create()
        .get()

    @Test
    fun `a callback with no sign-in waiting goes back to the app and the activity finishes`() {
        // The debug build's server is local, so an https callback is not one of its pages.
        val activity = deliver("com.stridelikeaboss.app:/oauth/callback?code=abc&state=xyz")

        val started = shadowOf(activity).nextStartedActivity
        assertEquals(ComponentName(app, MainActivity::class.java), started.component)
        assertEquals(
            Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP,
            started.flags and (Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        )
        assertTrue(activity.isFinishing)
    }

    @Test
    fun `an intent with no link opens the app and the activity finishes`() {
        val activity = Robolectric
            .buildActivity(OAuthCallbackActivity::class.java, Intent(Intent.ACTION_VIEW))
            .create()
            .get()

        assertEquals(ComponentName(app, MainActivity::class.java), shadowOf(activity).nextStartedActivity.component)
        assertTrue(activity.isFinishing)
    }

    @Test
    fun `the callback activity keeps the app in Recents`() {
        // On a cold start from a link the callback activity is the task's root,
        // so excludeFromRecents on it would hide the app's whole task.
        val info = app.packageManager.getActivityInfo(ComponentName(app, OAuthCallbackActivity::class.java), 0)

        assertEquals(0, info.flags and ActivityInfo.FLAG_EXCLUDE_FROM_RECENTS)
    }

    @Test
    fun `a callback the waiting sign-in owns is handed to it and the app shows`() {
        // The callbacks are the app's one SignInCallbacks, so a sign-in begun
        // on them waits for the next activity's callback.
        val callbacks = deliver("com.stridelikeaboss.app:/oauth/callback").callbacks
        val attempt = OAuthAttempt.start(ServerConfig.parse("http://10.0.2.2:4000", debugBuild = true))
        val state = attempt.authorizeUrl(
            AuthorizeDevice("Pixel 7", DeviceClass.PHONE)
        ).substringAfter("&state=").substringBefore('&')
        val results = mutableListOf<CallbackResult>()
        callbacks.begin(attempt) { results += it }

        val forged = deliver("com.stridelikeaboss.app:/oauth/callback?code=abc&state=forged")
        assertEquals("a forged callback leaves the sign-in waiting", emptyList<CallbackResult>(), results)
        assertEquals(ComponentName(app, MainActivity::class.java), shadowOf(forged).nextStartedActivity.component)

        val activity = deliver("com.stridelikeaboss.app:/oauth/callback?code=abc&state=$state")

        assertEquals(listOf<CallbackResult>(CallbackResult.Code("abc")), results)
        assertEquals(ComponentName(app, MainActivity::class.java), shadowOf(activity).nextStartedActivity.component)
        assertTrue(activity.isFinishing)
    }

    @Test
    fun `a page opened on the web goes to a named browser, never back to this app`() {
        installBrowser("org.example.browser")
        val url = "https://www.stridelikeaboss.com/oauth/callback?code=abc&web=1"

        val intent = CallbackNavigation.next(app, CallbackRoute.OpenOnWeb(url))

        assertEquals(Intent.ACTION_VIEW, intent.action)
        assertEquals(url, intent.dataString)
        assertEquals("org.example.browser", intent.`package`)
        assertTrue(intent.hasCategory(Intent.CATEGORY_BROWSABLE))
    }

    @Test
    fun `with no browser installed a page for the web opens the app instead`() {
        val url = "https://www.stridelikeaboss.com/oauth/callback?web=1"

        assertNull(WebFallback.intent(app, url))
        assertEquals(
            ComponentName(app, MainActivity::class.java),
            CallbackNavigation.next(app, CallbackRoute.OpenOnWeb(url)).component
        )
    }

    @Test
    fun `the default browser is picked, and this app never is`() {
        val own = "com.stridelikeaboss.app"

        assertEquals("b", WebFallback.pickBrowser(listOf("a", "b"), "b", own))
        assertEquals("a", WebFallback.pickBrowser(listOf("a", "b"), "android", own))
        assertEquals("a", WebFallback.pickBrowser(listOf(own, "a"), own, own))
        assertNull(WebFallback.pickBrowser(listOf(own), null, own))
        assertNull(WebFallback.pickBrowser(emptyList(), null, own))
    }
}
