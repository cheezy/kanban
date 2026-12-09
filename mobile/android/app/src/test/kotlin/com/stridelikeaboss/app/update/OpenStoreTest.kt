package com.stridelikeaboss.app.update

import android.app.Application
import android.content.Intent
import android.net.Uri
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf

@RunWith(AndroidJUnit4::class)
class OpenStoreTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()

    @Test
    fun `the store link opens in the app that views it`() {
        assertTrue(app.openStore(PlayStoreLink.OWN_LISTING))

        val intent = shadowOf(app).nextStartedActivity
        assertEquals(Intent.ACTION_VIEW, intent.action)
        assertEquals(Uri.parse(PlayStoreLink.OWN_LISTING), intent.data)
        assertEquals(Intent.FLAG_ACTIVITY_NEW_TASK, intent.flags and Intent.FLAG_ACTIVITY_NEW_TASK)
    }

    @Test
    fun `nothing happens when no app can open the link`() {
        shadowOf(app).checkActivities(true)

        assertFalse(app.openStore(PlayStoreLink.OWN_LISTING))
        assertNull(shadowOf(app).nextStartedActivity)
    }
}
