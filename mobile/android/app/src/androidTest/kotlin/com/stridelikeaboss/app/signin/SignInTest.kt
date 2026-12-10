package com.stridelikeaboss.app.signin

import android.content.Context
import android.content.Intent
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.app.MainActivity
import com.stridelikeaboss.app.R
import com.stridelikeaboss.core.designsystem.R as DesignR
import org.junit.After
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Signs in through the stub in allow, cancel, locked and offline modes: the
 * installed debug app, launched with the stub's name, runs the real view
 * model and flow against a browser that answers at once and the shared
 * fixtures. Nothing leaves the device. Internal because `MainActivity` is;
 * names stay without spaces, which D8 rejects below API 30.
 */
@OptIn(ExperimentalTestApi::class)
@RunWith(AndroidJUnit4::class)
internal class SignInTest {
    @get:Rule
    val compose = createEmptyComposeRule()

    private val context = ApplicationProvider.getApplicationContext<Context>()
    private var scenario: ActivityScenario<MainActivity>? = null

    @After
    fun closeTheApp() {
        scenario?.close()
    }

    private fun string(id: Int): String = context.getString(id)

    /** Launches the app with the stub named [mode] and presses Sign in. */
    private fun signIn(mode: String) {
        val launch = Intent(context, MainActivity::class.java).putExtra(SignInViewModel.STUB_EXTRA, mode)
        scenario = ActivityScenario.launch(launch)
        compose.waitUntilExactlyOneExists(hasText(string(DesignR.string.sign_in_action)), WAIT_MILLIS)
        compose.onNodeWithText(string(DesignR.string.sign_in_action)).performClick()
    }

    @Test
    fun allowSignsInAndShowsTheApp() {
        signIn("allow")

        compose.waitUntilDoesNotExist(hasText(string(DesignR.string.sign_in_tagline)), WAIT_MILLIS)
        compose.onNodeWithText(string(R.string.app_name)).assertIsDisplayed()
        compose.onNodeWithText(string(DesignR.string.sign_in_locked_title)).assertDoesNotExist()
    }

    @Test
    fun cancelReturnsToSignInWithNoError() {
        signIn("cancel")

        compose.waitUntilDoesNotExist(hasText(string(DesignR.string.sign_in_working)), WAIT_MILLIS)
        compose.onNodeWithText(string(DesignR.string.sign_in_action)).assertIsDisplayed()
        compose.onNodeWithText(string(DesignR.string.sign_in_failed)).assertDoesNotExist()
        compose.onNodeWithText(string(DesignR.string.sign_in_network_error)).assertDoesNotExist()
    }

    @Test
    fun lockedShowsTheLockedPanelInPlaceOfSignIn() {
        signIn("locked")

        compose.waitUntilExactlyOneExists(hasText(string(DesignR.string.sign_in_locked_title)), WAIT_MILLIS)
        compose.onNodeWithText(string(DesignR.string.sign_in_locked_action)).assertIsDisplayed()
        compose.onNodeWithText(string(DesignR.string.sign_in_action)).assertDoesNotExist()
    }

    @Test
    fun offlineShowsTheRetryMessageAndSignInAgain() {
        signIn("offline")

        compose.waitUntilExactlyOneExists(hasText(string(DesignR.string.sign_in_network_error)), WAIT_MILLIS)
        compose.onNodeWithText(string(DesignR.string.sign_in_action)).assertIsDisplayed()
    }

    private companion object {
        const val WAIT_MILLIS = 10_000L
    }
}
