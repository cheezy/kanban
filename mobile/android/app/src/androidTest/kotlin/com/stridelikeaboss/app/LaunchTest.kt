package com.stridelikeaboss.app

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Installs the app on a device or emulator, launches it and finds the placeholder.
 * Internal because `MainActivity` is; Kotlin still compiles the class public for JUnit.
 */
@RunWith(AndroidJUnit4::class)
internal class LaunchTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    @Test
    fun theAppLaunchesAndShowsThePlaceholder() {
        compose.onNodeWithText(compose.activity.getString(R.string.app_name)).assertIsDisplayed()
    }
}
