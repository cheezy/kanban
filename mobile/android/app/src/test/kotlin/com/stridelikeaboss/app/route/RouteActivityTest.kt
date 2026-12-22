package com.stridelikeaboss.app.route

import android.app.Application
import android.app.Notification
import android.app.NotificationManager
import android.content.Intent
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.stridelikeaboss.app.MainActivity
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.core.designsystem.R as DesignR
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config

/**
 * A widget row's tap in the running app, signed in through the debug build's
 * stub, whose server is the shared fixtures: at a launch, over the running
 * app, and where the same intent comes again and must open nothing.
 */
@RunWith(AndroidJUnit4::class)
@Config(qualifiers = "w411dp-h914dp-xxhdpi")
class RouteActivityTest {
    @get:Rule
    val compose = createEmptyComposeRule()

    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val manager = app.getSystemService(NotificationManager::class.java)
    private val back = app.getString(DesignR.string.shell_back)
    private val now = app.getString(DesignR.string.tab_now)
    private val nowTab = hasText(now) and hasClickAction()

    @Test
    fun `a review row tapped before the sign-in opens its review after it`() {
        signIn(row("review_requested", REVIEW_TASK)).use {
            compose.waitUntilExactlyOneExists(hasText(REVIEW_SUMMARY), WAIT_MILLIS)
        }
    }

    @Test
    fun `a review row tapped over the running app opens its review`() {
        signIn().use { scenario ->
            tap(scenario, row("review_requested", REVIEW_TASK))

            compose.waitUntilExactlyOneExists(hasText(REVIEW_SUMMARY), WAIT_MILLIS)
        }
    }

    @Test
    fun `a review opened over another review shows the second`() {
        signIn().use { scenario ->
            tap(scenario, row("review_requested", REVIEW_TASK))
            compose.waitUntilExactlyOneExists(hasText(REVIEW_SUMMARY), WAIT_MILLIS)

            tap(scenario, row("review_requested", OTHER_TASK))
            compose.waitForIdle()

            compose.waitUntilExactlyOneExists(hasText(REVIEW_SUMMARY), WAIT_MILLIS)
        }
    }

    @Test
    fun `a problem row opens Now at its card`() {
        signIn().use { scenario ->
            compose.onNode(hasText(app.getString(DesignR.string.tab_boards)) and hasClickAction()).performClick()

            tap(scenario, row("task_unclaimed", RELEASED_TASK))

            compose.waitUntilExactlyOneExists(hasText(RELEASED_TITLE), WAIT_MILLIS)
            compose.onNode(nowTab).assertIsSelected()
        }
    }

    @Test
    fun `an activity made again opens nothing a second time`() {
        signIn(row("review_requested", REVIEW_TASK)).use { scenario ->
            compose.waitUntilExactlyOneExists(hasText(REVIEW_SUMMARY), WAIT_MILLIS)
            compose.onNode(hasContentDescription(back)).performClick()
            compose.onNode(nowTab).performClick()

            scenario.recreate()
            compose.waitForIdle()

            compose.onNode(nowTab).assertIsSelected()
        }
    }

    @Test
    fun `a launch from Recents opens nothing`() {
        signIn(row("review_requested", REVIEW_TASK).addFlags(Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY)).use {
            compose.waitForIdle()

            compose.onNode(nowTab).assertIsSelected()
        }
    }

    @Test
    fun `opening a notification takes that one away`() {
        signIn().use { scenario ->
            show("review:task:1")
            show("review:task:2")

            tap(scenario, row("review_requested", REVIEW_TASK).putExtra("collapse_id", "review:task:1"))

            assertEquals(listOf("review:task:2"), shown())
        }
    }

    @Test
    fun `a launch from Recents takes no notification away`() {
        signIn().use { scenario ->
            show("review:task:1")

            val old = row("review_requested", REVIEW_TASK).putExtra("collapse_id", "review:task:1")
            tap(scenario, old.addFlags(Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY))

            assertEquals(listOf("review:task:1"), shown())
        }
    }

    @Test
    fun `an intent with no keys leaves the screen as it is`() {
        signIn().use { scenario ->
            compose.onNode(hasText(app.getString(DesignR.string.tab_boards)) and hasClickAction()).performClick()

            tap(scenario, Intent(app, MainActivity::class.java))
            compose.waitForIdle()

            compose.onNode(hasText(app.getString(DesignR.string.tab_boards)) and hasClickAction()).assertIsSelected()
        }
    }

    private fun row(kind: String, taskId: Int) = Intent(app, MainActivity::class.java)
        .putExtra("kind", kind)
        .putExtra("task_id", taskId.toString())
        .putExtra("board_id", "12")

    private fun show(tag: String) {
        val notification = Notification.Builder(app, "review_requested").setSmallIcon(DesignR.drawable.ic_notification)
        manager.notify(tag, 1, notification.build())
    }

    private fun shown() = manager.activeNotifications.map { shown -> shown.tag }

    private fun tap(scenario: ActivityScenario<MainActivity>, intent: Intent) {
        scenario.onActivity { activity ->
            InstrumentationRegistry.getInstrumentation().callActivityOnNewIntent(activity, intent)
        }
    }

    /** Launches the app signed out with [launch], presses Sign in and waits for the shell. */
    private fun signIn(launch: Intent = Intent(app, MainActivity::class.java)): ActivityScenario<MainActivity> {
        val scenario = ActivityScenario.launch<MainActivity>(launch.putExtra(SignInViewModel.STUB_EXTRA, "allow"))
        val signIn = app.getString(DesignR.string.sign_in_action)
        compose.waitUntilExactlyOneExists(hasText(signIn), WAIT_MILLIS)
        compose.onNodeWithText(signIn).performScrollTo().performClick()
        compose.waitUntilDoesNotExist(hasText(signIn), WAIT_MILLIS)
        return scenario
    }

    private companion object {
        const val WAIT_MILLIS = 5_000L

        /** The fixtures' review, which the stub answers for any task. */
        const val REVIEW_TASK = 4812
        const val OTHER_TASK = 4890
        const val REVIEW_SUMMARY = "Adds the sign-in screen and its view model, with tests for both themes."
        const val RELEASED_TASK = 4813
        const val RELEASED_TITLE = "Cache board columns offline"
    }
}
