package com.stridelikeaboss.app

import android.app.Application
import android.content.Intent
import androidx.browser.customtabs.CustomTabsIntent
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.lifecycle.Lifecycle
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.app.auth.installBrowser
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.feature.now.NowDestination
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf

/**
 * What the activity does with a web page the Sign in screen asks it to open,
 * and with a stop while a browser has the authorize page. The debug build's
 * stub stands in for the sign-in, with no Keystore asked.
 */
@RunWith(AndroidJUnit4::class)
class MainActivityTest {
    @get:Rule
    val compose = createEmptyComposeRule()

    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val newToStride = app.getString(DesignR.string.sign_in_create_account)
    private val signInAction = app.getString(DesignR.string.sign_in_action)
    private val working = app.getString(DesignR.string.sign_in_working)

    /** Launches the app signed out and presses New to Stride. */
    private fun pressNewToStride(): ActivityScenario<MainActivity> {
        val launch = Intent(app, MainActivity::class.java).putExtra(SignInViewModel.STUB_EXTRA, "allow")
        val scenario = ActivityScenario.launch<MainActivity>(launch)
        compose.waitUntilExactlyOneExists(hasText(newToStride), WAIT_MILLIS)
        compose.onNodeWithText(newToStride).performScrollTo().performClick()
        compose.waitForIdle()
        return scenario
    }

    @Test
    fun `New to Stride opens sign-up in a browser named by package`() {
        app.installBrowser("org.example.browser")

        pressNewToStride().use {
            val started = shadowOf(app).nextStartedActivity

            assertEquals(Intent.ACTION_VIEW, started.action)
            assertEquals("${BuildConfig.STRIDE_SERVER_URL}/users/register", started.dataString)
            assertEquals("org.example.browser", started.`package`)
        }
    }

    @Test
    fun `with no browser installed New to Stride opens nothing and the screen stays`() {
        pressNewToStride().use {
            assertNull(shadowOf(app).nextStartedActivity)
            compose.onNodeWithText(newToStride).assertIsDisplayed()
        }
    }

    @Test
    fun `a browser that went before the page could open leaves the screen as it is`() {
        // The browser answers the lookup, which asks about example.com, and then
        // refuses the server's page, as a browser just removed would.
        app.installBrowser("org.example.browser", onlyHost = "example.com")
        shadowOf(app).checkActivities(true)

        pressNewToStride().use {
            assertNull(shadowOf(app).nextStartedActivity)
            compose.onNodeWithText(newToStride).assertIsDisplayed()
        }
    }

    @Test
    fun `Open on the web from a Now card opens a Custom Tab in the named browser`() {
        app.installBrowser("org.example.browser", customTabs = true)
        val page = "https://www.stridelikeaboss.com/boards/7/tasks/2702?web=1"
        val launch = Intent(app, MainActivity::class.java).putExtra(SignInViewModel.STUB_EXTRA, "allow")

        ActivityScenario.launch<MainActivity>(launch).use { scenario ->
            scenario.onActivity { activity -> activity.navigator.open(NowDestination.Web(page)) }
            val started = shadowOf(app).nextStartedActivity

            assertEquals(page, started.dataString)
            assertEquals("org.example.browser", started.`package`)
            assertTrue(started.hasExtra(CustomTabsIntent.EXTRA_SESSION))
        }
    }

    @Test
    fun `Approve on tablet or web opens the task's review on the web in a Custom Tab`() {
        app.installBrowser("org.example.browser", customTabs = true)
        val launch = Intent(app, MainActivity::class.java).putExtra(SignInViewModel.STUB_EXTRA, "allow")

        ActivityScenario.launch<MainActivity>(launch).use { scenario ->
            scenario.onActivity { activity -> activity.openReviewOnWeb(2701) }
            val started = shadowOf(app).nextStartedActivity

            assertEquals("${BuildConfig.STRIDE_SERVER_URL}/review?task=2701&web=1", started.dataString)
            assertEquals("org.example.browser", started.`package`)
            assertTrue(started.hasExtra(CustomTabsIntent.EXTRA_SESSION))
        }
    }

    @Test
    fun `Open on the web from a task opens its page in a Custom Tab in the named browser`() {
        app.installBrowser("org.example.browser", customTabs = true)
        val launch = Intent(app, MainActivity::class.java).putExtra(SignInViewModel.STUB_EXTRA, "allow")

        ActivityScenario.launch<MainActivity>(launch).use { scenario ->
            scenario.onActivity { activity -> activity.openTaskOnWeb(boardId = 12, taskId = 2701) }
            val started = shadowOf(app).nextStartedActivity

            assertEquals("${BuildConfig.STRIDE_SERVER_URL}/boards/12/tasks/2701/edit?web=1", started.dataString)
            assertEquals("org.example.browser", started.`package`)
            assertTrue(started.hasExtra(CustomTabsIntent.EXTRA_SESSION))
        }
    }

    @Test
    fun `Open on the web from a target opens its page in a Custom Tab in the named browser`() {
        app.installBrowser("org.example.browser", customTabs = true)
        val launch = Intent(app, MainActivity::class.java).putExtra(SignInViewModel.STUB_EXTRA, "allow")

        ActivityScenario.launch<MainActivity>(launch).use { scenario ->
            scenario.onActivity { activity -> activity.targetNavigator.openOnWeb(31) }
            val started = shadowOf(app).nextStartedActivity

            assertEquals("${BuildConfig.STRIDE_SERVER_URL}/targets/31?web=1", started.dataString)
            assertEquals("org.example.browser", started.`package`)
            assertTrue(started.hasExtra(CustomTabsIntent.EXTRA_SESSION))
        }
    }

    @Test
    fun `with no browser installed Approve on tablet or web opens nothing`() {
        val launch = Intent(app, MainActivity::class.java).putExtra(SignInViewModel.STUB_EXTRA, "allow")

        ActivityScenario.launch<MainActivity>(launch).use { scenario ->
            scenario.onActivity { activity -> activity.openReviewOnWeb(2701) }

            assertNull(shadowOf(app).nextStartedActivity)
        }
    }

    @Test
    fun `a window given a new configuration beside the open browser keeps the sign-in waiting`() {
        pressSignInAndWait().use { scenario ->
            scenario.recreate()

            compose.waitForIdle()
            compose.onNodeWithText(working).assertIsDisplayed()
        }
    }

    @Test
    fun `the app sent to the back with the browser open and brought back shows Sign in again`() {
        pressSignInAndWait().use { scenario ->
            scenario.moveToState(Lifecycle.State.CREATED)
            scenario.moveToState(Lifecycle.State.RESUMED)

            compose.waitForIdle()
            compose.onNodeWithText(working).assertDoesNotExist()
            compose.onNodeWithText(signInAction).assertIsDisplayed()
        }
    }

    /** Launches the app with a browser that never answers, presses Sign in and waits for the page to open. */
    private fun pressSignInAndWait(): ActivityScenario<MainActivity> {
        val launch = Intent(app, MainActivity::class.java).putExtra(SignInViewModel.STUB_EXTRA, "waiting")
        val scenario = ActivityScenario.launch<MainActivity>(launch)
        compose.waitUntilExactlyOneExists(hasText(signInAction), WAIT_MILLIS)
        compose.onNodeWithText(signInAction).performScrollTo().performClick()
        compose.waitUntilExactlyOneExists(hasText(working), WAIT_MILLIS)
        compose.waitForIdle()
        return scenario
    }

    private companion object {
        const val WAIT_MILLIS = 5_000L
    }
}
