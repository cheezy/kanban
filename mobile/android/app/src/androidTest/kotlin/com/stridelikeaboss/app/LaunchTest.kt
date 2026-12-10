package com.stridelikeaboss.app

import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.R as DesignR
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Installs the app on a device or emulator, launches it and finds the Sign in
 * screen, which a newly installed app shows: its real token store, on the
 * device's Keystore, holds nothing. Internal because `MainActivity` is; Kotlin
 * still compiles the class public for JUnit.
 */
@OptIn(ExperimentalTestApi::class)
@RunWith(AndroidJUnit4::class)
internal class LaunchTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    @Test
    fun theAppLaunchesSignedOutAndShowsSignIn() {
        val signIn = compose.activity.getString(DesignR.string.sign_in_action)

        compose.waitUntilExactlyOneExists(hasText(signIn), WAIT_MILLIS)
        compose.onNodeWithText(compose.activity.getString(R.string.app_name)).assertIsDisplayed()
    }

    private companion object {
        const val WAIT_MILLIS = 10_000L
    }
}
