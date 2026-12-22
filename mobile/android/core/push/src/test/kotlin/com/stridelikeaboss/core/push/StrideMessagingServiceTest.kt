package com.stridelikeaboss.core.push

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.google.firebase.messaging.RemoteMessage
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

/** The app's ReleaseManifestTest checks how the service and Firebase are declared. */
@RunWith(AndroidJUnit4::class)
class StrideMessagingServiceTest {
    private val push = RecordingPush()
    private var refreshes = 0
    private val service = StrideMessagingService().also { service ->
        service.push = push
        service.widgets = WidgetRefresher { refreshes += 1 }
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
}
