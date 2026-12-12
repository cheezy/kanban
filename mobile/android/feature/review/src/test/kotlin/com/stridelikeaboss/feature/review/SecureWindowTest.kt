package com.stridelikeaboss.feature.review

import android.app.Activity
import android.view.Window
import android.view.WindowManager
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric

/** FLAG_SECURE is held while a review or one of its files shows, and given back as it was found. */
@RunWith(AndroidJUnit4::class)
class SecureWindowTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun `the flag is set while the screen shows and cleared when it leaves`() {
        var showing by mutableStateOf(true)
        var window: Window? = null
        compose.setContent {
            window = LocalContext.current.activity()?.window
            if (showing) SecureWindow()
        }
        compose.waitForIdle()
        assertTrue(checkNotNull(window).isSecure())

        showing = false
        compose.waitForIdle()
        assertFalse(checkNotNull(window).isSecure())
    }

    @Test
    fun `a second holder keeps the flag after the first leaves`() {
        val window = window()

        SecureHolds.take(window)
        SecureHolds.take(window)
        SecureHolds.release(window)
        assertTrue(window.isSecure())

        SecureHolds.release(window)
        assertFalse(window.isSecure())
    }

    @Test
    fun `a window that was already secure stays secure after the last holder leaves`() {
        val window = window()
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)

        SecureHolds.take(window)
        SecureHolds.release(window)
        assertTrue(window.isSecure())
    }

    @Test
    fun `a release with no hold leaves the window alone`() {
        val window = window()
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)

        SecureHolds.release(window)
        assertTrue(window.isSecure())
    }

    private fun window(): Window = Robolectric.buildActivity(Activity::class.java).setup().get().window

    private fun Window.isSecure(): Boolean = attributes.flags and WindowManager.LayoutParams.FLAG_SECURE != 0
}
