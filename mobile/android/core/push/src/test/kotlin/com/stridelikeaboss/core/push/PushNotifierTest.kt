package com.stridelikeaboss.core.push

import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.auth.SessionTokens
import com.stridelikeaboss.core.auth.TokenPair
import com.stridelikeaboss.core.auth.TokenStoreException
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

/** Which notifications are on the phone after the pushes that come. */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(AndroidJUnit4::class)
class PushNotifierTest {
    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val manager = context.getSystemService(NotificationManager::class.java)
    private val pair = TokenPair("example-access", "example-refresh")

    @Test
    fun `a push shows under its collapse id`() = runTest {
        notifier().show(push("review:task:4812", "W1 is ready"), "example-message")

        assertEquals(mapOf("review:task:4812" to "W1 is ready"), shown())
    }

    @Test
    fun `a message with no collapse id shows under its own id`() = runTest {
        notifier().show(mapOf("kind" to "mentioned", "title" to "Example"), "example-message")

        assertEquals(setOf("example-message"), shown().keys)
    }

    @Test
    fun `a message with no id at all still shows`() = runTest {
        notifier().show(mapOf("kind" to "mentioned", "title" to "Example"), null)

        assertEquals(mapOf(null to "Example"), shown())
    }

    @Test
    fun `a silent message shows nothing`() = runTest {
        notifier().show(mapOf("kind" to "task_reviewed", "count" to "2", "collapse_id" to "a"), "example-message")

        assertEquals(emptyMap<String?, String?>(), shown())
    }

    @Test
    fun `a second quiet-hours summary replaces the first`() = runTest {
        val notifier = notifier()

        notifier.show(push("quiet_hours_summary", "2 decisions waited"), "one")
        notifier.show(push("quiet_hours_summary", "3 decisions waited"), "two")

        assertEquals(mapOf("quiet_hours_summary" to "3 decisions waited"), shown())
    }

    @Test
    fun `updates sent one after another each keep their own notification`() = runTest {
        val notifier = notifier()

        notifier.show(push("goal_completed:1", "G1 is done"), "one")
        notifier.show(push("goal_completed:2", "G2 is done"), "two")
        notifier.show(push("mentioned:9", "You were mentioned"), "three")

        assertEquals(setOf("goal_completed:1", "goal_completed:2", "mentioned:9"), shown().keys)
    }

    @Test
    fun `a second update about the same thing replaces the first`() = runTest {
        val notifier = notifier()

        notifier.show(push("target_status_changed:3", "At risk"), "one")
        notifier.show(push("target_status_changed:3", "Missed"), "two")

        assertEquals(mapOf("target_status_changed:3" to "Missed"), shown())
    }

    @Test
    fun `a push that finds the app closed waits for the stored session and shows`() = runTest {
        val stored = CompletableDeferred<TokenPair?>()
        val showing = launch { notifier(SessionAnswering(stored::await)).show(push("a", "Example"), "one") }
        runCurrent()
        assertEquals("not before the session is known", emptyMap<String?, String?>(), shown())

        stored.complete(pair)
        showing.join()

        assertEquals(setOf("a"), shown().keys)
    }

    @Test
    fun `a signed-out phone shows nothing`() = runTest {
        notifier(FakeSession(pair = null)).show(push("a", "Example"), "one")

        assertEquals(emptyMap<String?, String?>(), shown())
    }

    @Test
    fun `a session that ends while a push is drawn takes it back`() = runTest {
        val answers = ArrayDeque(listOf(pair, null))
        notifier().show(push("b", "Another"), "one")

        notifier(SessionAnswering(answers::removeFirst)).show(push("a", "Example"), "two")

        assertEquals("only its own", setOf("b"), shown().keys)
    }

    @Test
    fun `a session that cannot be read now still shows the push`() = runTest {
        val locked = SessionAnswering { throw TokenStoreException(IOException("not now")) }

        notifier(locked).show(push("a", "Example"), "one")

        assertEquals(setOf("a"), shown().keys)
    }

    @Test
    fun `opening a notification takes that one away`() = runTest {
        val notifier = notifier()
        notifier.show(push("a", "Example"), "one")
        notifier.show(push("b", "Another"), "two")

        notifier.dismiss(RouteKeys("mentioned", taskId = null, boardId = null, collapseId = "a"))

        assertEquals(setOf("b"), shown().keys)
    }

    @Test
    fun `a widget row's tap takes no notification away`() = runTest {
        val notifier = notifier()
        notifier.show(mapOf("title" to "Example"), null)

        notifier.dismiss(RouteKeys("review_requested", taskId = 1, boardId = 2))

        assertEquals(1, shown().size)
    }

    @Test
    fun `clearing takes every notification away`() = runTest {
        val notifier = notifier()
        notifier.show(push("a", "Example"), "one")
        notifier.show(push("b", "Another"), "two")

        notifier.clear()

        assertEquals(emptyMap<String?, String?>(), shown())
    }

    private fun notifier(session: SessionTokens = FakeSession(pair)) = PushNotifier(context, session, FakeTaps(context))

    private fun push(collapseId: String, title: String) =
        mapOf("kind" to "mentioned", "collapse_id" to collapseId, "title" to title)

    /** The title of each notification on the phone, by its tag. */
    private fun shown(): Map<String?, String?> = manager.activeNotifications.associate { shown ->
        shown.tag to shown.notification.extras.getString(Notification.EXTRA_TITLE)
    }
}
