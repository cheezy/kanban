package com.stridelikeaboss.app

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.app.auth.OAuthCallbackHandlers
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.core.designsystem.R as DesignR
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * App Links on a device, sent to the app by name as Android sends a verified
 * one, since no build here can be verified. Names stay without spaces, which
 * D8 rejects below API 30.
 */
@OptIn(ExperimentalTestApi::class)
@RunWith(AndroidJUnit4::class)
class RouteTest {
    @get:Rule
    val compose = createEmptyComposeRule()

    private val context = ApplicationProvider.getApplicationContext<Context>()
    private var scenario: ActivityScenario<MainActivity>? = null

    @After
    fun closeTheApp() {
        scenario?.close()
    }

    @Test
    fun anAppLinkOpensTheReview() {
        signIn()

        context.startActivity(
            Intent(Intent.ACTION_VIEW, Uri.parse("$SITE/boards/12/tasks/4812/edit"))
                .addCategory(Intent.CATEGORY_BROWSABLE)
                .setPackage(context.packageName)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        )

        compose.waitUntilExactlyOneExists(hasText(REVIEW_SUMMARY), WAIT_MILLIS)
    }

    @Test
    fun theClaimedPagesReachTheLinkActivity() {
        assumeTrue("Android 12 reads the advanced patterns", Build.VERSION.SDK_INT >= Build.VERSION_CODES.S)
        val paths = listOf(
            "/review",
            "/agents",
            "/boards/12",
            "/boards/12/goals/2684",
            "/boards/12/tasks/4812/edit",
            "/targets/3"
        )

        assertEquals(paths.associateWith { listOf(LINK_ACTIVITY) }, paths.associateWith { path -> handlers(path) })
    }

    @Test
    fun boardSettingsAndNewStayOut() {
        val paths = listOf("/boards/new", "/boards/12/settings", "/targets/new", "/targets/archived")

        assertEquals(paths.associateWith { emptyList<String>() }, paths.associateWith { path -> handlers(path) })
    }

    @Test
    fun anUnverifiedAppLinkStaysWithTheBrowser() {
        assumeTrue("Android 12 opens only verified links", Build.VERSION.SDK_INT >= Build.VERSION_CODES.S)
        val link = Intent(Intent.ACTION_VIEW, Uri.parse("$SITE/review")).addCategory(Intent.CATEGORY_BROWSABLE)

        val opened = link.resolveActivity(context.packageManager)

        assertEquals("the app claims the page", listOf(LINK_ACTIVITY), handlers("/review"))
        assertEquals(false, opened?.packageName == context.packageName)
    }

    private fun handlers(path: String): List<String> = OAuthCallbackHandlers.of(context, "$SITE$path")

    private fun signIn() {
        val launch = Intent(context, MainActivity::class.java).putExtra(SignInViewModel.STUB_EXTRA, "allow")
        scenario = ActivityScenario.launch(launch)
        val signIn = context.getString(DesignR.string.sign_in_action)
        compose.waitUntilExactlyOneExists(hasText(signIn), WAIT_MILLIS)
        compose.onNodeWithText(signIn).performClick()
        // The avatar over the bar, or the rail's last row on a tablet.
        val name = context.getString(DesignR.string.shell_settings)
        val settings = hasContentDescription(name) or hasText(name)
        compose.waitUntilExactlyOneExists(settings and hasClickAction(), WAIT_MILLIS)
    }

    private companion object {
        const val WAIT_MILLIS = 10_000L
        const val SITE = "https://www.stridelikeaboss.com"
        const val LINK_ACTIVITY = "com.stridelikeaboss.app.route.LinkActivity"

        /** The fixtures' review, which the stub answers for any task. */
        const val REVIEW_SUMMARY = "Adds the sign-in screen and its view model, with tests for both themes."
    }
}
