package com.stridelikeaboss.app.widget

import androidx.compose.runtime.Composable
import androidx.glance.ColorFilter
import androidx.glance.GlanceModifier
import androidx.glance.GlanceTheme
import androidx.glance.Image
import androidx.glance.ImageProvider
import androidx.glance.action.Action
import androidx.glance.action.clickable
import androidx.glance.appwidget.appWidgetBackground
import androidx.glance.background
import androidx.glance.color.ColorProvider
import androidx.glance.color.ColorProviders
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.ColumnScope
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.layout.size
import androidx.glance.layout.width
import androidx.glance.material3.ColorProviders
import androidx.glance.text.Text
import androidx.glance.unit.ColorProvider
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideColors
import com.stridelikeaboss.core.designsystem.StrideDayNight
import com.stridelikeaboss.core.push.RouteKeys
import com.stridelikeaboss.widget.R

/**
 * The design's colours in both themes; the launcher picks the theme. The
 * scheme is the generated one, never the wallpaper's.
 */
internal object DecisionsWidgetColors {
    val scheme: ColorProviders = ColorProviders(light = StrideDayNight.dayScheme, dark = StrideDayNight.nightScheme)

    val line: ColorProvider = dayNight { colors -> colors.line }

    val note: ColorProvider = dayNight { colors -> colors.ink3 }

    fun dayNight(color: (StrideColors) -> androidx.compose.ui.graphics.Color): ColorProvider =
        ColorProvider(day = color(StrideDayNight.day), night = color(StrideDayNight.night))
}

/** Draws [face] in its border; [onOpen] is what a tap at its keys does. */
@Composable
internal fun DecisionsWidgetView(face: DecisionsWidgetFace, onOpen: (RouteKeys) -> Action) {
    Box(
        GlanceModifier
            .fillMaxSize()
            .appWidgetBackground()
            .background(
                ImageProvider(R.drawable.widget_frame),
                colorFilter = ColorFilter.tint(DecisionsWidgetColors.line)
            )
            .clickable(onOpen(DecisionsWidgetEntry.OPEN_NOW))
            .padding(DecisionsWidgetFit.BORDER)
    ) {
        Column(
            GlanceModifier
                .fillMaxSize()
                .background(
                    ImageProvider(R.drawable.widget_face),
                    colorFilter = ColorFilter.tint(GlanceTheme.colors.surfaceVariant)
                )
                .padding(DecisionsWidgetFit.PADDING)
        ) {
            when (face.layout) {
                DecisionsWidgetLayout.SMALL -> SmallFace(face)
                DecisionsWidgetLayout.MEDIUM -> MediumFace(face, onOpen)
            }
        }
    }
}

/** The logo at the top, and the count, its label and the note at the bottom. */
@Composable
private fun ColumnScope.SmallFace(face: DecisionsWidgetFace) {
    if (face.showsLogo) Logo()
    Spacer(GlanceModifier.defaultWeight())
    // The board's 34 px line and 4 px gap: a TextView's own line is that tall, so no gap is added.
    face.count?.let { count ->
        Text(count, style = DecisionsWidgetType.SMALL_COUNT.style(GlanceTheme.colors.onSurface))
    }
    if (face.showsHeading) Heading(face)
    Note(face)
}

/** The title and the count on one line, then the first decisions. */
@Composable
private fun MediumFace(face: DecisionsWidgetFace, onOpen: (RouteKeys) -> Action) {
    Row(GlanceModifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        if (face.showsLogo) {
            Logo()
            Spacer(GlanceModifier.width(DecisionsWidgetFit.GAP))
        }
        Heading(face, GlanceModifier.defaultWeight())
        face.count?.let { count ->
            Spacer(GlanceModifier.width(DecisionsWidgetFit.GAP))
            Text(count, style = DecisionsWidgetType.MEDIUM_COUNT.style(GlanceTheme.colors.onSurface))
        }
    }
    for (row in face.rows) {
        DecisionRow(row, onOpen)
    }
    Note(face, GlanceModifier.padding(top = DecisionsWidgetFit.GAP))
}

@Composable
private fun Logo() {
    Image(
        provider = ImageProvider(DesignR.drawable.ic_stride_logo_tile),
        contentDescription = null,
        modifier = GlanceModifier.size(DecisionsWidgetFit.LOGO)
    )
}

@Composable
private fun Heading(face: DecisionsWidgetFace, modifier: GlanceModifier = GlanceModifier) {
    Text(face.heading, modifier, DecisionsWidgetType.HEADING.style(GlanceTheme.colors.onSurface))
}

@Composable
private fun Note(face: DecisionsWidgetFace, modifier: GlanceModifier = GlanceModifier) {
    face.note?.let { note -> Text(note, modifier, DecisionsWidgetType.NOTE.style(DecisionsWidgetColors.note)) }
}

/** A decision under its line. The gap above belongs to its tap area, so a tap between rows opens the lower one. */
@Composable
private fun DecisionRow(row: DecisionsWidgetRow, onOpen: (RouteKeys) -> Action) {
    Column(
        GlanceModifier
            .fillMaxWidth()
            .clickable(onOpen(row.tap))
            .padding(top = DecisionsWidgetFit.GAP)
    ) {
        Spacer(
            GlanceModifier
                .fillMaxWidth()
                .height(DecisionsWidgetFit.BORDER)
                .background(DecisionsWidgetColors.line)
        )
        Row(
            GlanceModifier
                .fillMaxWidth()
                .padding(vertical = DecisionsWidgetFit.ROW_PADDING),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Image(
                provider = ImageProvider(R.drawable.widget_dot),
                contentDescription = null,
                modifier = GlanceModifier.size(DecisionsWidgetFit.DOT),
                colorFilter = ColorFilter.tint(DecisionsWidgetColors.dayNight(row.kind::color))
            )
            Spacer(GlanceModifier.width(DecisionsWidgetFit.GAP))
            row.identifier?.let { identifier ->
                Text(identifier, style = DecisionsWidgetType.IDENTIFIER.style(DecisionsWidgetColors.note))
                Spacer(GlanceModifier.width(DecisionsWidgetFit.GAP))
            }
            Text(
                text = row.text,
                modifier = GlanceModifier.defaultWeight(),
                style = DecisionsWidgetType.ROW.style(GlanceTheme.colors.onSurface),
                maxLines = 1 // lesson-ok: a widget cannot grow to fit wrapped text; TalkBack reads all of it
            )
        }
    }
}
