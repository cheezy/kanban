package com.stridelikeaboss.core.push

import android.app.NotificationManager
import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf

@RunWith(AndroidJUnit4::class)
class SystemNotificationAccessTest {
    private val context: Context = ApplicationProvider.getApplicationContext()

    @Test
    fun `Android 13 asks for a permission`() {
        assertTrue(SystemNotificationAccess(context, sdk = 33).asksPermission)
    }

    @Test
    fun `Android 12L asks for none`() {
        assertFalse(SystemNotificationAccess(context, sdk = 32).asksPermission)
    }

    @Test
    fun `the running Android is asked by default`() {
        assertTrue(SystemNotificationAccess(context).asksPermission)
    }

    @Test
    fun `notifications off in Android settings are off`() {
        turn(on = false)

        assertFalse(SystemNotificationAccess(context).enabled())
    }

    @Test
    fun `notifications turned on again in Android settings are on`() {
        val access = SystemNotificationAccess(context)
        turn(on = false)
        turn(on = true)

        assertTrue(access.enabled())
    }

    private fun turn(on: Boolean) {
        shadowOf(context.getSystemService(NotificationManager::class.java)).setNotificationsEnabled(on)
    }
}
