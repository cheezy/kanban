package com.stridelikeaboss.core.push

import android.app.NotificationManager
import android.content.Context
import android.os.Bundle
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.google.firebase.messaging.RemoteMessage
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

/** The app's ReleaseManifestTest checks how the service and Firebase are declared. */
@RunWith(AndroidJUnit4::class)
class StrideMessagingServiceTest {
    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val push = RecordingPush()
    private var refreshes = 0
    private val service = StrideMessagingService().also { service ->
        service.push = push
        service.widgets = WidgetRefresher { refreshes += 1 }
        service.notifier = PushNotifier(context, FakeSession(), FakeTaps(context))
    }

    @Test
    fun `a new token goes to the registration`() {
        service.onNewToken("example-token")

        assertEquals(listOf("onNewToken example-token"), push.calls)
    }

    @Test
    fun `a message refreshes the widgets once`() {
        val message = RemoteMessage.Builder("example").addData("kind", "review_requested").build()

        service.onMessageReceived(message)

        assertEquals(1, refreshes)
    }

    @Test
    fun `a message with no data refreshes the widgets`() {
        service.onMessageReceived(RemoteMessage.Builder("example").build())

        assertEquals(1, refreshes)
    }

    @Test
    fun `a new token refreshes no widget`() {
        service.onNewToken("example-token")

        assertEquals(0, refreshes)
    }

    @Test
    fun `a message reaches no push registration`() {
        service.onMessageReceived(RemoteMessage.Builder("example").build())

        assertEquals(emptyList<String>(), push.calls)
    }

    @Test
    fun `a data-only message is drawn on its own channel before the service returns`() {
        val message = RemoteMessage.Builder("example")
            .addData("kind", "goal_completed")
            .addData("collapse_id", "goal_completed:7")
            .addData("title", "G7 is done")
            .addData("count", "2")
            .build()

        service.onMessageReceived(message)

        val shown = shown().single()
        assertEquals("goal_completed:7", shown.tag)
        assertEquals("goal_completed", shown.notification.channelId)
        assertEquals(2, shown.notification.number)
    }

    @Test
    fun `a message with no collapse id goes by its message id`() {
        val message = RemoteMessage.Builder("example").setMessageId("example-message").addData("title", "Example")

        service.onMessageReceived(message.build())

        assertEquals("example-message", shown().single().tag)
    }

    @Test
    fun `a message whose text is only in a notification block is left to Android`() {
        val message = RemoteMessage(
            Bundle().apply {
                putString("gcm.n.e", "1")
                putString("gcm.n.title", "Example")
                putString("kind", "review_requested")
            }
        )
        assertEquals("Firebase reads the block", "Example", message.notification?.title)

        service.onMessageReceived(message)

        assertEquals("the app draws it no second time", 0, shown().size)
        assertEquals(1, refreshes)
    }

    private fun shown() = context.getSystemService(NotificationManager::class.java).activeNotifications
}
