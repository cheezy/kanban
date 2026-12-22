package com.stridelikeaboss.app.widget

import android.content.Context
import android.content.Intent
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.RemoteViews
import android.widget.TextView
import androidx.compose.ui.unit.DpSize
import androidx.glance.GlanceTheme
import androidx.glance.appwidget.ExperimentalGlanceRemoteViewsApi
import androidx.glance.appwidget.GlanceRemoteViews
import androidx.glance.appwidget.action.actionStartActivity
import com.stridelikeaboss.core.push.RouteKeys

/** Draws the widget as Android does: Glance's RemoteViews, applied by the launcher. */
internal object WidgetDrawing {
    @OptIn(ExperimentalGlanceRemoteViewsApi::class)
    suspend fun remoteViews(context: Context, data: DecisionsWidgetData, size: DpSize): RemoteViews =
        GlanceRemoteViews().compose(context, size) {
            GlanceTheme(DecisionsWidgetColors.scheme) {
                DecisionsWidgetView(DecisionsWidgetFaces(context).face(data, size)) { keys ->
                    actionStartActivity(tapIntent(keys))
                }
            }
        }.remoteViews

    suspend fun view(context: Context, data: DecisionsWidgetData, size: DpSize): View {
        val launcher = FrameLayout(context)
        return remoteViews(context, data, size).apply(context, launcher)
    }

    /** [view] and all it holds, from the top. */
    fun views(view: View): List<View> {
        val group = view as? ViewGroup ?: return listOf(view)
        return listOf(view) + List(group.childCount) { child -> views(group.getChildAt(child)) }.flatten()
    }

    /** Every text the widget holds, from the top. */
    fun texts(view: View): List<String> = views(view).filterIsInstance<TextView>().map { text -> text.text.toString() }

    /** Taps [text], which lands on the nearest view around it that takes taps, as on a phone. */
    fun tap(view: View, text: String) {
        var target: View? = views(view).first { it is TextView && it.text.toString() == text }
        while (target != null && !target.hasOnClickListeners()) target = target.parent as? ViewGroup
        checkNotNull(target) { "nothing around \"$text\" takes a tap" }.performClick()
    }

    /** Stands in for the app's intent factory, which the app's own tests cover. */
    private fun tapIntent(keys: RouteKeys): Intent = Intent("com.stridelikeaboss.app.widget.TEST").apply {
        for ((name, value) in keys.toMap()) putExtra(name, value)
    }
}
