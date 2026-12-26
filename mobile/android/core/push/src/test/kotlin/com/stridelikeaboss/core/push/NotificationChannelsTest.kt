package com.stridelikeaboss.core.push

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.R as DesignR
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith

/** The channels Android's settings list for the app. */
@RunWith(AndroidJUnit4::class)
class NotificationChannelsTest {
    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val manager = context.getSystemService(NotificationManager::class.java)

    @Test
    fun `channels are created once at first launch with translated names`() {
        NotificationChannels.create(context.inLocale("de"))
        NotificationChannels.create(context.inLocale("de"))

        assertEquals(
            mapOf(
                "review_requested" to "Überprüfung angefordert",
                "task_unclaimed" to "Aufgabe zurückgegeben",
                "claim_expired" to "Übernahme abgelaufen",
                "after_goal_failed" to "Ziel-Hook fehlgeschlagen",
                "quiet_hours_summary" to "Ruhezeiten",
                "task_reviewed" to "Überprüfung erfasst",
                "goal_completed" to "Ziel abgeschlossen",
                "target_status_changed" to "Status der Zielvorgabe geändert",
                "mentioned" to "Erwähnt",
                "agent_waiting" to "Agent wartet",
                "other" to "Andere Benachrichtigungen"
            ),
            manager.notificationChannels.associate { channel -> channel.id to channel.name }
        )
        assertEquals("one of each", 11, manager.notificationChannels.size)
    }

    @Test
    fun `channel names, details and groups read in Japanese`() {
        val japanese = context.inLocale("ja")

        NotificationChannels.create(japanese)

        assertEquals("レビューが依頼されました", channel("review_requested").name)
        assertEquals("その他の通知", channel("other").name)
        assertEquals(
            japanese.getString(DesignR.string.settings_event_review_requested_detail),
            channel("review_requested").description
        )
        assertEquals(
            listOf(DesignR.string.settings_decisions, DesignR.string.settings_updates).map(japanese::getString),
            manager.notificationChannelGroups.map { group -> group.name }
        )
    }

    @Test
    fun `every locale names every channel`() {
        val unnamed = LOCALES.flatMap { tag ->
            NotificationChannels.create(context.inLocale(tag))
            manager.notificationChannels.filter { channel -> channel.name.isNullOrBlank() }.map { "$tag ${it.id}" }
        }

        assertEquals(emptyList<String>(), unnamed)
    }

    @Test
    fun `no locale but English shows an English name`() {
        NotificationChannels.create(context.inLocale("en"))
        val english = names()

        val untranslated = (LOCALES - "en").flatMap { tag ->
            NotificationChannels.create(context.inLocale(tag))
            names().filter { (id, name) -> english[id] == name }.map { (id, _) -> "$tag $id" }
        }

        assertEquals(emptyList<String>(), untranslated)
    }

    @Test
    fun `the decisions a push can name are in the Decisions group`() {
        NotificationChannels.create(context)

        assertEquals(
            DecisionPush.entries.map { decision -> decision.push }.toSet() + "quiet_hours_summary",
            manager.notificationChannels.filter { channel -> channel.group == "decisions" }.map { it.id }.toSet()
        )
    }

    @Test
    fun `the other events are in the Updates group`() {
        NotificationChannels.create(context)

        assertEquals(
            setOf("task_reviewed", "goal_completed", "target_status_changed", "mentioned", "agent_waiting"),
            manager.notificationChannels.filter { channel -> channel.group == "updates" }.map { it.id }.toSet()
        )
    }

    @Test
    fun `the channel for an unknown event is in no group`() {
        NotificationChannels.create(context)

        assertNull(channel("other").group)
    }

    @Test
    fun `a decision comes up on the screen and an update waits in the shade`() {
        NotificationChannels.create(context)

        assertEquals(NotificationManager.IMPORTANCE_HIGH, channel("review_requested").importance)
        assertEquals(NotificationManager.IMPORTANCE_DEFAULT, channel("task_reviewed").importance)
        assertEquals(NotificationManager.IMPORTANCE_DEFAULT, channel("other").importance)
    }

    @Test
    fun `a muted channel stays muted when the channels are made again`() {
        NotificationChannels.create(context)
        channel("claim_expired").importance = NotificationManager.IMPORTANCE_NONE

        NotificationChannels.create(context)

        assertEquals(NotificationManager.IMPORTANCE_NONE, channel("claim_expired").importance)
    }

    @Test
    fun `a muted channel takes its name in a new language`() {
        NotificationChannels.create(context)
        channel("claim_expired").importance = NotificationManager.IMPORTANCE_NONE

        NotificationChannels.create(context.inLocale("de"))

        assertEquals("Übernahme abgelaufen", channel("claim_expired").name)
        assertEquals(NotificationManager.IMPORTANCE_NONE, channel("claim_expired").importance)
    }

    private fun channel(id: String): NotificationChannel = manager.getNotificationChannel(id)

    private fun names() = manager.notificationChannels.associate { channel -> channel.id to channel.name.toString() }

    private companion object {
        val LOCALES = listOf("de", "en", "es", "fr", "ja", "pt", "zh-Hans")
    }
}
