package com.stridelikeaboss.app.push

import android.app.Application
import android.app.NotificationManager
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment

/** The channels the application itself makes, as Firebase starts it for a push with no activity. */
@RunWith(AndroidJUnit4::class)
class NotificationChannelsAtLaunchTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val manager = app.getSystemService(NotificationManager::class.java)

    @Test
    fun `the application makes the channels with no activity open`() {
        assertEquals(11, manager.notificationChannels.size)
        assertEquals("Review requested", name("review_requested"))
    }

    @Test
    fun `the names follow a change of the app's language`() {
        RuntimeEnvironment.setQualifiers("ja")

        app.onConfigurationChanged(app.resources.configuration)

        assertEquals("レビューが依頼されました", name("review_requested"))
        assertEquals("その他の通知", name("other"))
    }

    private fun name(id: String) = manager.getNotificationChannel(id).name
}
