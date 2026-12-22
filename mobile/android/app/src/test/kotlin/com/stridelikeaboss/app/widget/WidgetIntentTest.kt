package com.stridelikeaboss.app.widget

import android.content.Context
import android.content.Intent
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.app.MainActivity
import com.stridelikeaboss.core.push.RouteKeys
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config

/** The intent a tap on the widget starts. */
@RunWith(AndroidJUnit4::class)
@Config(application = android.app.Application::class)
class WidgetIntentTest {
    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val review = RouteKeys("review_requested", 2701, 7)

    @Test
    fun `a tap opens the app's own activity, by name`() {
        assertEquals(MainActivity::class.java.name, intent(review).component?.className)
        assertEquals(context.packageName, intent(review).component?.packageName)
    }

    @Test
    fun `a tap comes to the activity already open`() {
        val flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or
            Intent.FLAG_ACTIVITY_SINGLE_TOP

        assertEquals(flags, intent(review).flags)
    }

    @Test
    fun `the push's keys read back from the extras`() {
        val intent = intent(review)

        assertEquals(review, RouteKeys.of(intent::getStringExtra))
    }

    @Test
    fun `two rows' intents are two to Android`() {
        assertFalse(intent(review).filterEquals(intent(review.copy(taskId = 2702))))
        assertFalse(intent(review).filterEquals(intent(review.copy(kind = "claim_expired"))))
    }

    @Test
    fun `two targets' intents are two to Android`() {
        val target = RouteKeys("target_status_changed", taskId = null, boardId = null, targetId = 31)

        assertFalse(intent(target).filterEquals(intent(target.copy(targetId = 32))))
        assertFalse(intent(target).filterEquals(intent(target.copy(collapseId = "target_status_changed:31"))))
    }

    private fun intent(keys: RouteKeys) = WidgetModule.openIntent(context, keys)
}
