package com.stridelikeaboss.app.push

import android.app.NotificationManager
import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** The channels the device's own Android lists for the app once its process has started. */
@RunWith(AndroidJUnit4::class)
internal class NotificationChannelsTest {
    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val manager = context.getSystemService(NotificationManager::class.java)

    @Test
    fun theAppStartsWithAChannelForEachEvent() {
        val groups = manager.notificationChannels.associate { channel -> channel.id to channel.group }

        assertEquals(
            mapOf(
                "review_requested" to "decisions",
                "task_unclaimed" to "decisions",
                "claim_expired" to "decisions",
                "after_goal_failed" to "decisions",
                "quiet_hours_summary" to "decisions",
                "task_reviewed" to "updates",
                "goal_completed" to "updates",
                "target_status_changed" to "updates",
                "mentioned" to "updates",
                "agent_waiting" to "updates",
                "other" to null
            ),
            groups
        )
        assertTrue("each has a name", manager.notificationChannels.none { channel -> channel.name.isNullOrBlank() })
    }
}
