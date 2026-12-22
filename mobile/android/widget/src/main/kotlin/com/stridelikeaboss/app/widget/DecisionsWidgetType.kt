package com.stridelikeaboss.app.widget

import android.content.Context
import android.graphics.Typeface
import android.text.StaticLayout
import android.text.TextPaint
import android.util.TypedValue
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.glance.text.FontFamily
import androidx.glance.text.FontWeight
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import kotlin.math.ceil

/**
 * The widget's text styles. The sizes are the design's; the face is the
 * system's own, since a launcher cannot load an app's font, and Glance has no
 * semibold, so the design's 600 is bold.
 */
internal enum class DecisionsWidgetType(
    private val design: androidx.compose.ui.text.TextStyle,
    private val weight: FontWeight,
    private val family: FontFamily,
    private val typeface: Typeface
) {
    SMALL_COUNT(StrideTextStyles.largeTitle, FontWeight.Bold, FontFamily.SansSerif, Typeface.DEFAULT_BOLD),
    MEDIUM_COUNT(StrideTextStyles.title, FontWeight.Bold, FontFamily.SansSerif, Typeface.DEFAULT_BOLD),
    HEADING(StrideTextStyles.noticeTitle, FontWeight.Bold, FontFamily.SansSerif, Typeface.DEFAULT_BOLD),
    NOTE(StrideTextStyles.rowNote, FontWeight.Normal, FontFamily.SansSerif, Typeface.DEFAULT),
    IDENTIFIER(StrideTextStyles.code, FontWeight.Normal, FontFamily.Monospace, Typeface.MONOSPACE),
    ROW(StrideTextStyles.detail, FontWeight.Normal, FontFamily.SansSerif, Typeface.DEFAULT);

    fun style(color: ColorProvider): TextStyle =
        TextStyle(color = color, fontSize = design.fontSize, fontWeight = weight, fontFamily = family)

    internal fun paint(context: Context): TextPaint = TextPaint(TextPaint.ANTI_ALIAS_FLAG).also { paint ->
        paint.typeface = typeface
        paint.textSize = TypedValue.applyDimension(
            TypedValue.COMPLEX_UNIT_SP,
            design.fontSize.value,
            context.resources.displayMetrics
        )
    }
}

/** How much room a text takes at the phone's font size, asked before the launcher draws it. */
internal interface DecisionsWidgetMeasure {
    /** The height of [text] wrapped at [width]. */
    fun height(text: String, type: DecisionsWidgetType, width: Dp): Dp

    /** The width of [text] on one line. */
    fun width(text: String, type: DecisionsWidgetType): Dp
}

/** Measures with the fonts and the font size of [context], as a TextView lays a text out. */
internal class SystemWidgetMeasure(private val context: Context) : DecisionsWidgetMeasure {
    private val density: Float get() = context.resources.displayMetrics.density

    override fun height(text: String, type: DecisionsWidgetType, width: Dp): Dp {
        val wrap = (width.value * density).toInt().coerceAtLeast(1)
        val layout = StaticLayout.Builder.obtain(text, 0, text.length, type.paint(context), wrap)
            .setUseLineSpacingFromFallbacks(true)
            .build()
        return (layout.height / density).dp
    }

    override fun width(text: String, type: DecisionsWidgetType): Dp =
        (ceil(type.paint(context).measureText(text)) / density).dp
}
