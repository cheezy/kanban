package com.stridelikeaboss.core.push

import android.app.Notification
import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.R as DesignR
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** What Android is asked to draw for each push. */
@RunWith(AndroidJUnit4::class)
class PushNotificationFactoryTest {
    private val context = ApplicationProvider.getApplicationContext<Context>()

    @Test
    fun `every event type has a channel with Open only`() {
        NotificationChannels.create(context)
        val wrong = NotificationKind.entries.filterNot { kind ->
            val notification = notification("kind" to kind.push, "title" to "Example")
            val label = if (kind == NotificationKind.REVIEW_REQUESTED) "Open review" else "Open"
            notification.channelId == kind.push && notification.actions.map { it.title } == listOf(label)
        }

        assertEquals(emptyList<NotificationKind>(), wrong)
    }

    @Test
    fun `no notification can approve`() {
        val more = NotificationKind.entries.filterNot { kind ->
            val notification = notification("kind" to kind.push, "title" to "Example")
            val action = notification.actions.single()
            action.actionIntent == notification.contentIntent && action.remoteInputs.isNullOrEmpty()
        }

        assertEquals("each action only opens the app, as a tap does", emptyList<NotificationKind>(), more)
    }

    @Test
    fun `the number comes from the payload count`() {
        assertEquals(4, notification("title" to "Example", "count" to "4").number)
    }

    @Test
    fun `an unknown event type uses the default channel`() {
        val notification = notification("kind" to "task_archived", "title" to "Example")

        assertEquals("other", notification.channelId)
        assertEquals("Open", notification.actions.single().title)
        assertEquals("Other notifications", notification.text(Notification.EXTRA_SUB_TEXT))
    }

    @Test
    fun `a message with no kind uses the default channel`() {
        assertEquals("other", notification("title" to "Example").channelId)
    }

    @Test
    fun `a missing count leaves the number unset`() {
        assertEquals(0, notification("title" to "Example").number)
    }

    @Test
    fun `the tag is the payload's collapse id`() {
        val message = message("title" to "Example", "collapse_id" to "review:task:4812")

        assertEquals("review:task:4812", message.keys.collapseId)
        assertEquals("review:task:4812", tapOf(message).getStringExtra("collapse_id"))
    }

    @Test
    fun `the lock-screen public version hides the title`() {
        val notification = notification(
            "kind" to "review_requested",
            "title" to "W2701 is ready for review",
            "body" to "Add seat count",
            "count" to "3"
        )

        assertEquals(Notification.VISIBILITY_PRIVATE, notification.visibility)
        assertEquals("Review requested", notification.publicVersion.text(Notification.EXTRA_TITLE))
        assertEquals("nothing of the push", emptyList<String>(), notification.publicVersion.serverTexts())
        assertNull("nor an action", notification.publicVersion.actions)
        assertEquals("on the push's own channel", "review_requested", notification.publicVersion.channelId)
    }

    @Test
    fun `a boolean, negative or fractional count is refused`() {
        val taken = listOf("true", "-1", "1.5").filter { count ->
            notification("title" to "Example", "count" to count).number != 0
        }

        assertEquals(emptyList<String>(), taken)
    }

    // hide_titles_in_notifications on: the server leaves out a task's title and still sends the counts.

    @Test
    fun `with titles hidden a review shows the identifier and the counts as sent`() {
        val counts = "2 checks passed\n1 check failed\nHolds up 3 tasks"
        val notification = notification(
            "kind" to "review_requested",
            "title" to "W2701 is ready for review",
            "body" to counts
        )

        assertEquals("W2701 is ready for review", notification.text(Notification.EXTRA_TITLE))
        assertEquals(counts, notification.text(Notification.EXTRA_TEXT))
        assertEquals(counts, notification.text(Notification.EXTRA_BIG_TEXT))
    }

    @Test
    fun `with titles hidden a push of a title alone gets no body`() {
        val notification = notification("kind" to "goal_completed", "title" to "W2701 is complete")

        assertEquals("W2701 is complete", notification.text(Notification.EXTRA_TITLE))
        assertNull(notification.text(Notification.EXTRA_TEXT))
        assertNull(notification.text(Notification.EXTRA_BIG_TEXT))
    }

    @Test
    fun `the lock-screen version of a target push does not name the target`() {
        val notification = notification(
            "kind" to "target_status_changed",
            "title" to "Example launch",
            "body" to "At risk"
        )

        assertEquals("Target status changed", notification.publicVersion.text(Notification.EXTRA_TITLE))
        assertEquals(emptyList<String>(), notification.publicVersion.serverTexts("Example launch", "At risk"))
    }

    @Test
    fun `the lock-screen version is the same with titles hidden or shown`() {
        val hidden = notification("kind" to "claim_expired", "title" to "A claim expired")
        val shown = notification("kind" to "claim_expired", "title" to "W7 expired", "body" to "Example task")

        assertEquals(texts(hidden.publicVersion), texts(shown.publicVersion))
    }

    // The quiet-hours summary: a title and a count, no body and no ids.

    @Test
    fun `the quiet-hours summary shows its count and no body`() {
        val notification = summary()

        assertEquals("3 decisions waited", notification.text(Notification.EXTRA_TITLE))
        assertNull(notification.text(Notification.EXTRA_TEXT))
        assertEquals(3, notification.number)
    }

    @Test
    fun `the quiet-hours summary uses its own channel and one Open action`() {
        assertEquals("quiet_hours_summary", summary().channelId)
        assertEquals("Open", summary().actions.single().title)
        assertEquals("Quiet hours", summary().text(Notification.EXTRA_SUB_TEXT))
    }

    @Test
    fun `a push for a muted channel is not moved to another`() {
        NotificationChannels.create(context)
        val manager = context.getSystemService(android.app.NotificationManager::class.java)
        manager.getNotificationChannel("mentioned").importance = android.app.NotificationManager.IMPORTANCE_NONE

        assertEquals("mentioned", notification("kind" to "mentioned", "title" to "Example").channelId)
    }

    @Test
    fun `an update held in quiet hours uses its event's channel and not the summary's`() {
        assertEquals("goal_completed", notification("kind" to "goal_completed", "title" to "Example").channelId)
    }

    @Test
    fun `the action and the lock-screen version read in Japanese`() {
        val japanese = context.inLocale("ja")

        val notification = notification("kind" to "review_requested", "title" to "Example", context = japanese)

        assertEquals("レビューが依頼されました", notification.publicVersion.text(Notification.EXTRA_TITLE))
        assertEquals("レビューが依頼されました", notification.text(Notification.EXTRA_SUB_TEXT))
        assertEquals(japanese.getString(DesignR.string.notify_action_open_review), notification.actions.single().title)
        assertNotEquals("Open review", notification.actions.single().title)
    }

    @Test
    fun `the header names the event and shows the time`() {
        val notification = notification("kind" to "review_requested", "title" to "Example")

        assertEquals("Review requested", notification.text(Notification.EXTRA_SUB_TEXT))
        assertTrue(notification.extras.getBoolean(Notification.EXTRA_SHOW_WHEN))
        assertTrue(notification.publicVersion.extras.getBoolean(Notification.EXTRA_SHOW_WHEN))
    }

    @Test
    fun `the title and the body are shown as they come`() {
        val body = "Add seat count\nTests pass, 1 pattern finding\nHolds up 3 tasks"

        val notification = notification("title" to "W2701 is ready", "body" to body)

        assertEquals("W2701 is ready", notification.text(Notification.EXTRA_TITLE))
        assertEquals(body, notification.text(Notification.EXTRA_TEXT))
        assertEquals("every line, once opened out", body, notification.text(Notification.EXTRA_BIG_TEXT))
    }

    @Test
    fun `a missing title adds none`() {
        val notification = notification("kind" to "mentioned", "body" to "Example")

        assertNull(notification.text(Notification.EXTRA_TITLE))
        assertEquals("Example", notification.text(Notification.EXTRA_TEXT))
    }

    @Test
    fun `the mark and the accent are Stride's in light`() {
        val notification = notification("title" to "Example")

        assertEquals(DesignR.drawable.ic_notification, notification.smallIcon.resId)
        assertEquals(context.getColor(DesignR.color.stride_orange_ink), notification.color)
    }

    @Test
    @Config(qualifiers = "night")
    fun `the accent is the dark theme's at night`() {
        val night = notification("title" to "Example").color
        val day = context.createConfigurationContext(
            android.content.res.Configuration().apply { uiMode = android.content.res.Configuration.UI_MODE_NIGHT_NO }
        ).getColor(DesignR.color.stride_orange_ink)

        assertEquals(context.getColor(DesignR.color.stride_orange_ink), night)
        assertNotEquals(day, night)
    }

    @Test
    fun `the tap is immutable and names the app's own activity`() {
        val tap = shadowOf(notification("title" to "Example").contentIntent)

        assertTrue(tap.isImmutable)
        assertTrue(tap.isActivity)
        assertEquals(context.packageName, tap.savedIntent.component?.packageName)
        assertEquals(FakeTaps.ACTIVITY, tap.savedIntent.component?.className)
    }

    @Test
    fun `a tap takes its notification away`() {
        val flags = notification("title" to "Example").flags

        assertTrue(flags and Notification.FLAG_AUTO_CANCEL != 0)
    }

    @Test
    fun `the tap carries the push's keys and neither its title nor its body`() {
        val tap = tapOf(
            message("kind" to "claim_expired", "task_id" to "5", "title" to "W5", "body" to "Example", "count" to "1")
        )

        assertEquals(setOf("kind", "task_id", "collapse_id"), tap.extras?.keySet())
    }

    @Test
    fun `a later push about something else leaves the first one's tap as it was`() {
        val first = notification("kind" to "target_status_changed", "target_id" to "31", "title" to "Example")

        notification("kind" to "target_status_changed", "target_id" to "32", "title" to "Example")

        assertEquals("31", shadowOf(first.contentIntent).savedIntent.getStringExtra("target_id"))
    }

    private fun summary() = notification(
        "kind" to "quiet_hours_summary",
        "route" to "now",
        "collapse_id" to "quiet_hours_summary",
        "title" to "3 decisions waited",
        "count" to "3"
    )

    private fun message(vararg data: Pair<String, String>) = PushMessage.of(mapOf(*data), "example-message")

    private fun notification(vararg data: Pair<String, String>, context: Context = this.context): Notification =
        PushNotificationFactory(context, FakeTaps(context)).notification(message(*data))

    private fun tapOf(message: PushMessage) = shadowOf(
        PushNotificationFactory(context, FakeTaps(context)).notification(message).contentIntent
    ).savedIntent

    private fun Notification.text(extra: String): String? = extras.getCharSequence(extra)?.toString()

    /** Every text a notification holds, by the name of its extra. */
    private fun texts(notification: Notification): Map<String, String> = notification.extras.keySet()
        .mapNotNull { name -> notification.text(name)?.let { text -> name to text } }
        .toMap()

    /** What of [sent] the notification says anywhere. */
    private fun Notification.serverTexts(
        vararg sent: String = arrayOf("W2701", "ready for review", "seat count")
    ): List<String> = sent.filter { part ->
        texts(this).values.any { text -> part in text } || part in tickerText.orEmpty()
    }

    private fun CharSequence?.orEmpty(): CharSequence = this ?: ""
}
