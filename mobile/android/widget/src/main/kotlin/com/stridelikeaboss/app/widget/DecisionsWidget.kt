package com.stridelikeaboss.app.widget

import android.content.Context
import androidx.compose.ui.unit.DpSize
import androidx.glance.GlanceId
import androidx.glance.GlanceTheme
import androidx.glance.LocalSize
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.SizeMode
import androidx.glance.appwidget.action.actionStartActivity
import androidx.glance.appwidget.provideContent
import androidx.glance.currentState
import androidx.glance.state.GlanceStateDefinition
import com.stridelikeaboss.widget.R

/**
 * The home screen widget (design section 6.13): how many decisions wait on the
 * person and, where there is room, the first of them. It shows no title, asks
 * the server nothing and decides nothing: a tap opens the app.
 */
internal class DecisionsWidget : GlanceAppWidget(errorUiLayout = R.layout.widget_title) {
    override val sizeMode: SizeMode = SizeMode.Responsive(DecisionsWidgetFit.SIZES)

    override val stateDefinition: GlanceStateDefinition<DecisionsWidgetData> =
        DecisionsWidgetState { context -> DecisionsWidgetLoader.of(context).load() }

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        val open = context.decisionsWidget.source().open
        val faces = DecisionsWidgetFaces(context)
        provideContent {
            GlanceTheme(DecisionsWidgetColors.scheme) {
                DecisionsWidgetView(
                    face = faces.face(currentState(), LocalSize.current),
                    onOpen = { keys -> actionStartActivity(open(keys)) }
                )
            }
        }
    }
}

/** What the widget draws of its data at a size, in the language and at the font size of [context]. */
internal class DecisionsWidgetFaces(context: Context) {
    private val words = DecisionsWidgetWords(context)
    private val fit = DecisionsWidgetFit(SystemWidgetMeasure(context))

    fun face(data: DecisionsWidgetData, size: DpSize): DecisionsWidgetFace =
        fit.fit(words.face(data, DecisionsWidgetFit.layout(size)), size)
}
