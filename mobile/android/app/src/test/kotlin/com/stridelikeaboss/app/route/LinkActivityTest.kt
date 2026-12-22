package com.stridelikeaboss.app.route

import android.app.Application
import android.content.ComponentName
import android.content.Intent
import android.content.pm.ActivityInfo
import android.net.Uri
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.app.MainActivity
import com.stridelikeaboss.app.auth.installBrowser
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.Shadows.shadowOf

/** Where an App Link goes: to the app, or to a browser by name, never back here. */
@RunWith(AndroidJUnit4::class)
class LinkActivityTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val main = ComponentName(app, MainActivity::class.java)

    @Test
    fun `a page the app shows is handed to the app's one task and the activity finishes`() {
        val activity = Robolectric.buildActivity(LinkActivity::class.java, link(TASK_PAGE)).create().get()

        val started = shadowOf(activity).nextStartedActivity
        assertEquals(main, started.component)
        assertEquals(TASK_PAGE, started.dataString)
        assertEquals(APP_FLAGS, started.flags and APP_FLAGS)
        assertTrue(activity.isFinishing)
    }

    @Test
    fun `a comment's fragment goes on with its page`() {
        assertEquals("$TASK_PAGE#comment-9", LinkNavigation.next(app, link("$TASK_PAGE#comment-9")).dataString)
    }

    @Test
    fun `a page the app has no screen for goes to a named browser, marked web=1`() {
        app.installBrowser(BROWSER)

        val next = LinkNavigation.next(app, link("$SITE/boards/12/tasks/new/edit"))

        assertEquals("$SITE/boards/12/tasks/new/edit?web=1", next.dataString)
        assertEquals(BROWSER, next.`package`)
    }

    @Test
    fun `a web=1 page goes to a named browser as it is, never back to this app`() {
        app.installBrowser(BROWSER)

        val next = LinkNavigation.next(app, link("$TASK_PAGE?web=1"))

        assertEquals("$TASK_PAGE?web=1", next.dataString)
        assertEquals(BROWSER, next.`package`)
    }

    @Test
    fun `with no browser a page for the web opens the app without it`() {
        val next = LinkNavigation.next(app, link("$TASK_PAGE?web=1"))

        assertEquals(main, next.component)
        assertNull(next.data)
    }

    @Test
    fun `another app's link to another site opens the app without it`() {
        app.installBrowser(BROWSER)

        val next = LinkNavigation.next(app, link("https://evil.example/review"))

        assertEquals(main, next.component)
        assertNull(next.data)
    }

    @Test
    fun `an intent with no link opens the app`() {
        val next = LinkNavigation.next(app, Intent(Intent.ACTION_VIEW))

        assertEquals(main, next.component)
        assertNull(next.data)
    }

    @Test
    fun `a link brought back from Recents opens the app without it`() {
        val old = link(TASK_PAGE).addFlags(Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY)

        val next = LinkNavigation.next(app, old)

        assertEquals(main, next.component)
        assertNull(next.data)
    }

    @Test
    fun `another app's extras never go on with a link`() {
        val next = LinkNavigation.next(app, link(TASK_PAGE).putExtra("kind", "review_requested"))

        assertNull(next.extras)
    }

    @Test
    fun `the link activity keeps the app in Recents`() {
        val info = app.packageManager.getActivityInfo(ComponentName(app, LinkActivity::class.java), 0)

        assertEquals(0, info.flags and ActivityInfo.FLAG_EXCLUDE_FROM_RECENTS)
    }

    private fun link(url: String) = Intent(Intent.ACTION_VIEW, Uri.parse(url))

    private companion object {
        const val SITE = "https://www.stridelikeaboss.com"
        const val TASK_PAGE = "$SITE/boards/12/tasks/2701/edit"
        const val BROWSER = "org.example.browser"
        const val APP_FLAGS =
            Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
    }
}
