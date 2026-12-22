package com.stridelikeaboss.app.push

import android.app.Application
import android.app.Notification
import android.app.NotificationManager
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.app.MainActivity
import com.stridelikeaboss.app.widget.WidgetModule
import com.stridelikeaboss.core.auth.SessionTokens
import com.stridelikeaboss.core.auth.SessionWriter
import com.stridelikeaboss.core.auth.TokenPair
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.push.PushNotifier
import com.stridelikeaboss.core.push.RouteKeys
import com.stridelikeaboss.core.push.WidgetRefresher
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.flow.flowOf
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config

/**
 * What the app's graph builds its notifications from. Its application is a
 * plain one: the app's own starts a watcher that finds nobody signed in and
 * takes the notifications away, sometimes before a test has looked.
 */
@RunWith(AndroidJUnit4::class)
@Config(application = Application::class)
class NotificationModuleTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val manager = app.getSystemService(NotificationManager::class.java)
    private val notifier: PushNotifier =
        NotificationModule.pushNotifier(app, NoSession, NotificationModule.tapIntents(app))

    @Test
    fun `a push's tap opens the app's own activity with its keys`() {
        val keys = RouteKeys("mentioned", taskId = 5, boardId = 7, commentId = 9, collapseId = "mentioned:5")

        val intent = NotificationModule.tapIntents(app).intent(keys)

        assertEquals(MainActivity::class.java.name, intent.component?.className)
        assertEquals(app.packageName, intent.component?.packageName)
        assertEquals(keys, RouteKeys.of(intent::getStringExtra))
    }

    @Test
    fun `a sign-out takes the last person's notifications away`() {
        show("mentioned:9")

        watch(signedIn = false)

        assertEquals(0, manager.activeNotifications.size)
    }

    @Test
    fun `a launch that finds the person signed in keeps the notifications`() {
        show("mentioned:9")

        watch(signedIn = true)

        assertEquals(listOf("mentioned:9"), manager.activeNotifications.map { shown -> shown.tag })
    }

    /** Runs the graph's watcher until it has acted on [signedIn], which it does before it refreshes the widget. */
    private fun watch(signedIn: Boolean) {
        val acted = CountDownLatch(1)
        WidgetModule.widgetSignInWatcher(flowOf(signedIn), WidgetRefresher { acted.countDown() }, notifier).start()
        assertTrue("the watcher acted", acted.await(WAIT_SECONDS, TimeUnit.SECONDS))
    }

    private fun show(tag: String) {
        val notification = Notification.Builder(app, "mentioned").setSmallIcon(DesignR.drawable.ic_notification)
        manager.notify(tag, 1, notification.build())
    }

    @OptIn(SessionWriter::class)
    private object NoSession : SessionTokens {
        override suspend fun read(): TokenPair? = null

        override suspend fun rotate(previous: TokenPair, next: TokenPair): Boolean = false

        override suspend fun clear() = Unit
    }

    private companion object {
        const val WAIT_SECONDS = 5L
    }
}
