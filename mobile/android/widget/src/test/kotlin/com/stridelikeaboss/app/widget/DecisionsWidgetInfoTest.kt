package com.stridelikeaboss.app.widget

import android.appwidget.AppWidgetProviderInfo
import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import android.util.Xml
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.widget.R
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.xmlpull.v1.XmlPullParser

/** What the launcher is told of the widget: its sizes, and that Android itself never wakes the app for it. */
@RunWith(AndroidJUnit4::class)
class DecisionsWidgetInfoTest {
    private val context = ApplicationProvider.getApplicationContext<Context>()

    @Test
    fun `the receiver names the widget's info`() {
        val receiver = context.packageManager.getReceiverInfo(
            ComponentName(context, DecisionsWidgetReceiver::class.java),
            PackageManager.GET_META_DATA
        )

        assertEquals(R.xml.decisions_widget_info, receiver.metaData.getInt("android.appwidget.provider"))
    }

    @Test
    fun `the receiver hosts the decisions widget`() {
        assertEquals(DecisionsWidget::class, DecisionsWidgetReceiver().glanceAppWidget::class)
    }

    @Test
    fun `Android updates nothing by itself`() {
        assertEquals(0, attribute(android.R.attr.updatePeriodMillis))
    }

    @Test
    fun `the widget resizes both ways`() {
        assertEquals(
            AppWidgetProviderInfo.RESIZE_HORIZONTAL or AppWidgetProviderInfo.RESIZE_VERTICAL,
            attribute(android.R.attr.resizeMode)
        )
    }

    @Test
    fun `the first drawing is the title alone`() {
        assertEquals(R.layout.widget_title, attribute(android.R.attr.initialLayout, resource = true))
    }

    private fun attribute(name: Int, resource: Boolean = false): Int {
        val parser = context.resources.getXml(R.xml.decisions_widget_info)
        while (parser.eventType != XmlPullParser.START_TAG) parser.next()
        val values = context.obtainStyledAttributes(Xml.asAttributeSet(parser), intArrayOf(name))
        return try {
            if (resource) values.getResourceId(0, 0) else values.getInt(0, -1)
        } finally {
            values.recycle()
        }
    }
}
