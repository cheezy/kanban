package com.stridelikeaboss.app.push

import android.app.Application
import android.content.Intent
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.app.MainActivity
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.core.designsystem.R as DesignR
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * Turn on notifications in the running app, signed in through the debug
 * build's stub: it stands between Sign in and the shell until it is answered,
 * and a launch that names no answer goes straight to the shell.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h914dp-xxhdpi")
class NotifyPromptActivityTest {
    @get:Rule
    val compose = createEmptyComposeRule()

    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val title = app.getString(DesignR.string.notify_title)
    private val turnOn = app.getString(DesignR.string.notify_turn_on)
    private val notNow = app.getString(DesignR.string.notify_not_now)
    private val now = app.getString(DesignR.string.tab_now)

    @Test
    fun `signing in shows the prompt in place of the shell`() {
        signIn("grant").use {
            compose.waitUntilExactlyOneExists(hasText(title), WAIT_MILLIS)
            compose.waitUntilDoesNotExist(hasText(now) and hasClickAction(), WAIT_MILLIS)
        }
    }

    @Test
    fun `turning notifications on opens the shell`() {
        signIn("grant").use {
            press(turnOn)

            compose.waitUntilExactlyOneExists(hasText(now) and hasClickAction(), WAIT_MILLIS)
            compose.waitUntilDoesNotExist(hasText(title), WAIT_MILLIS)
        }
    }

    @Test
    fun `turning them on while Android refuses them opens the shell too`() {
        signIn("deny").use {
            press(turnOn)

            compose.waitUntilExactlyOneExists(hasText(now) and hasClickAction(), WAIT_MILLIS)
        }
    }

    @Test
    fun `Not now opens the shell`() {
        signIn("fail").use {
            press(notNow)

            compose.waitUntilExactlyOneExists(hasText(now) and hasClickAction(), WAIT_MILLIS)
        }
    }

    @Test
    fun `a save the server refuses keeps the prompt with a notice`() {
        signIn("fail").use {
            press(turnOn)

            compose.waitUntilExactlyOneExists(
                hasText(app.getString(DesignR.string.notify_save_failed)),
                WAIT_MILLIS
            )
            compose.waitUntilExactlyOneExists(hasText(title), WAIT_MILLIS)
        }
    }

    @Test
    fun `an answered prompt stays away after a new configuration`() {
        signIn("grant").use { scenario ->
            press(notNow)
            compose.waitUntilExactlyOneExists(hasText(now) and hasClickAction(), WAIT_MILLIS)

            scenario.recreate()

            compose.waitUntilExactlyOneExists(hasText(now) and hasClickAction(), WAIT_MILLIS)
            compose.waitUntilDoesNotExist(hasText(title), WAIT_MILLIS)
        }
    }

    @Test
    fun `a stubbed launch that names no answer opens on the shell`() {
        signIn(null).use {
            compose.waitUntilExactlyOneExists(hasText(now) and hasClickAction(), WAIT_MILLIS)
        }
    }

    @Test
    fun `a stub keeps nothing on the device`() {
        signIn("grant").use {
            press(turnOn)
            compose.waitUntilExactlyOneExists(hasText(now) and hasClickAction(), WAIT_MILLIS)

            assertTrue(app.filesDir.resolve("push").list().isNullOrEmpty())
        }
    }

    @Test
    fun `an answer the stub does not know shows no prompt`() {
        assertEquals(StubNotify.ANSWERED, StubNotify.named("maybe"))
    }

    private fun press(button: String) {
        compose.waitUntilExactlyOneExists(hasText(button) and hasClickAction(), WAIT_MILLIS)
        compose.onNodeWithText(button).performClick()
    }

    private fun signIn(answer: String?): ActivityScenario<MainActivity> {
        val launch = Intent(app, MainActivity::class.java)
            .putExtra(SignInViewModel.STUB_EXTRA, "allow")
            .putExtra(NotifyModule.STUB_EXTRA, answer)
        val scenario = ActivityScenario.launch<MainActivity>(launch)
        val signIn = app.getString(DesignR.string.sign_in_action)
        compose.waitUntilExactlyOneExists(hasText(signIn), WAIT_MILLIS)
        compose.onNodeWithText(signIn).performScrollTo().performClick()
        return scenario
    }

    private companion object {
        const val WAIT_MILLIS = 5_000L
    }
}
