package com.stridelikeaboss.app.settings

import android.app.Application
import android.content.Intent
import android.provider.Settings
import androidx.browser.customtabs.CustomTabsIntent
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextReplacement
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.app.BuildConfig
import com.stridelikeaboss.app.MainActivity
import com.stridelikeaboss.app.StubApp.Companion.OUTER
import com.stridelikeaboss.app.StubApp.Companion.OUTER_ON_ITS_SIDE
import com.stridelikeaboss.app.auth.installBrowser
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.core.designsystem.R as DesignR
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * Settings in the running app, signed in through the debug build's stub: the
 * avatar opens it, its rows lead to Android and the web, and signing out of
 * the stub shows Sign in, where the person can sign in again.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h914dp-xxhdpi")
class SettingsActivityTest {
    @get:Rule
    val compose = createEmptyComposeRule()

    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val now = hasText(app.getString(DesignR.string.tab_now)) and hasClickAction()
    private val avatar = hasContentDescription(app.getString(DesignR.string.shell_settings))
    private val signIn = app.getString(DesignR.string.sign_in_action)
    private val signOut = app.getString(DesignR.string.settings_sign_out)
    private val confirm = app.getString(DesignR.string.settings_sign_out_confirm)

    @Test
    fun `the avatar opens Settings with the person, and back returns to Now`() {
        openSettings().use {
            compose.onNode(hasContentDescription(app.getString(DesignR.string.shell_back_to_now))).performClick()

            compose.waitUntilExactlyOneExists(now, WAIT_MILLIS)
            compose.waitUntilDoesNotExist(hasText(signOut), WAIT_MILLIS)
        }
    }

    @Test
    fun `the sound and vibration row opens this app's notification settings in Android`() {
        openSettings().use {
            press(app.getString(DesignR.string.settings_android_sounds))

            val started = shadowOf(app).nextStartedActivity
            assertEquals(Settings.ACTION_APP_NOTIFICATION_SETTINGS, started.action)
            assertEquals(app.packageName, started.getStringExtra(Settings.EXTRA_APP_PACKAGE))
        }
    }

    @Test
    fun `Manage your other devices opens them on the web in a Custom Tab`() {
        app.installBrowser("org.example.browser", customTabs = true)
        openSettings().use {
            press(app.getString(DesignR.string.settings_manage_devices))

            val started = shadowOf(app).nextStartedActivity
            assertEquals("${BuildConfig.STRIDE_SERVER_URL}/users/settings?section=devices", started.dataString)
            assertTrue(started.hasExtra(CustomTabsIntent.EXTRA_SESSION))
        }
    }

    @Test
    fun `Privacy Policy opens on the web in a Custom Tab`() {
        app.installBrowser("org.example.browser", customTabs = true)
        openSettings().use {
            press(app.getString(DesignR.string.settings_privacy_policy))

            val started = shadowOf(app).nextStartedActivity
            assertEquals("${BuildConfig.STRIDE_SERVER_URL}/privacy", started.dataString)
            assertTrue(started.hasExtra(CustomTabsIntent.EXTRA_SESSION))
        }
    }

    @Test
    fun `Delete your account opens its section of the web's settings in a Custom Tab`() {
        app.installBrowser("org.example.browser", customTabs = true)
        openSettings().use {
            press(app.getString(DesignR.string.settings_delete_account))

            val started = shadowOf(app).nextStartedActivity
            assertEquals("${BuildConfig.STRIDE_SERVER_URL}/users/settings?section=danger_zone", started.dataString)
            assertTrue(started.hasExtra(CustomTabsIntent.EXTRA_SESSION))
        }
    }

    @Test
    fun `a new configuration keeps Settings open`() {
        openSettings().use { scenario ->
            scenario.recreate()

            compose.waitUntilExactlyOneExists(hasText(signOut), WAIT_MILLIS)
        }
    }

    @Test
    fun `a confirmed sign-out shows Sign in, and signing in again opens on Now`() {
        openSettings().use {
            press(signOut)
            compose.waitUntilExactlyOneExists(hasText(confirm) and hasClickAction() and inDialog, WAIT_MILLIS)
            compose.onNode(hasText(confirm) and hasClickAction() and inDialog).performClick()
            compose.waitUntilExactlyOneExists(hasText(signIn), WAIT_MILLIS)

            compose.onNodeWithText(signIn).performScrollTo().performClick()

            compose.waitUntilExactlyOneExists(now, WAIT_MILLIS)
            compose.waitUntilDoesNotExist(hasText(signOut), WAIT_MILLIS)
        }
    }

    @Test
    @Config(qualifiers = OUTER)
    fun `turning the outer display keeps the time picked`() {
        openSettings().use { scenario ->
            RuntimeEnvironment.setQualifiers(OUTER_ON_ITS_SIDE)
            scenario.recreate()
            press(app.getString(DesignR.string.settings_quiet_starts))
            compose.waitUntil(WAIT_MILLIS) { typed.fetchSemanticsNodes().size == 2 }
            typed[0].performTextReplacement("07")
            typed[1].performTextReplacement("30")

            RuntimeEnvironment.setQualifiers(OUTER)
            scenario.recreate()

            // Upright there is room for the clock face, whose hour and minutes are chosen and not typed.
            compose.waitUntilExactlyOneExists(hasText("07") and chosen, WAIT_MILLIS)
            compose.waitUntilExactlyOneExists(hasText("30") and chosen, WAIT_MILLIS)
            typed.assertCountEquals(0)
        }
    }

    private val inDialog = hasAnyAncestor(isDialog())
    private val chosen = SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.RadioButton) and inDialog
    private val typed get() = compose.onAllNodes(hasSetTextAction() and inDialog)

    private fun press(row: String) {
        compose.onNodeWithText(row).performScrollTo().performClick()
        compose.waitForIdle()
    }

    /** Signs in through the stub and opens Settings, which then shows the fixtures' person. */
    private fun openSettings(): ActivityScenario<MainActivity> {
        val launch = Intent(app, MainActivity::class.java).putExtra(SignInViewModel.STUB_EXTRA, "allow")
        val scenario = ActivityScenario.launch<MainActivity>(launch)
        compose.waitUntilExactlyOneExists(hasText(signIn), WAIT_MILLIS)
        compose.onNodeWithText(signIn).performScrollTo().performClick()
        compose.waitUntilExactlyOneExists(avatar, WAIT_MILLIS)
        compose.onNode(avatar).performClick()
        // The settings come above the rows a test presses and move them, so a tap before then can miss.
        compose.waitUntilExactlyOneExists(hasText(PERSON), WAIT_MILLIS)
        compose.waitUntilExactlyOneExists(hasText(app.getString(DesignR.string.settings_quiet_starts)), WAIT_MILLIS)
        return scenario
    }

    private companion object {
        const val WAIT_MILLIS = 5_000L

        /** The fixtures' person. */
        const val PERSON = "Alex Example"
    }
}
