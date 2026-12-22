package com.stridelikeaboss.app.widget

import android.content.Context
import android.content.res.Configuration
import android.view.LayoutInflater
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.TextView
import androidx.compose.ui.graphics.Color
import androidx.glance.unit.ColorProvider
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.StrideDayNight
import com.stridelikeaboss.core.designsystem.component.DecisionKind
import com.stridelikeaboss.widget.R
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

/** The widget's colours in both themes: the generated tokens, whatever the wallpaper. */
@RunWith(AndroidJUnit4::class)
class DecisionsWidgetColorsTest {
    private val day = context(Configuration.UI_MODE_NIGHT_NO)
    private val night = context(Configuration.UI_MODE_NIGHT_YES)

    @Test
    fun `the face and its text take the generated scheme in light`() {
        assertEquals(StrideDayNight.dayScheme.surfaceVariant, DecisionsWidgetColors.scheme.surfaceVariant.on(day))
        assertEquals(StrideDayNight.dayScheme.onSurface, DecisionsWidgetColors.scheme.onSurface.on(day))
    }

    @Test
    fun `the face and its text take the generated scheme in dark`() {
        assertEquals(StrideDayNight.nightScheme.surfaceVariant, DecisionsWidgetColors.scheme.surfaceVariant.on(night))
        assertEquals(StrideDayNight.nightScheme.onSurface, DecisionsWidgetColors.scheme.onSurface.on(night))
    }

    @Test
    fun `the border and the notes take their tokens in both themes`() {
        assertEquals(StrideDayNight.day.line, DecisionsWidgetColors.line.on(day))
        assertEquals(StrideDayNight.night.line, DecisionsWidgetColors.line.on(night))
        assertEquals(StrideDayNight.day.ink3, DecisionsWidgetColors.note.on(day))
        assertEquals(StrideDayNight.night.ink3, DecisionsWidgetColors.note.on(night))
    }

    @Test
    fun `a dot takes its kind's colour in dark as well`() {
        val dot = DecisionsWidgetColors.dayNight(DecisionKind.HookFailed::color)

        assertEquals(DecisionKind.HookFailed.color(StrideDayNight.day), dot.on(day))
        assertEquals(DecisionKind.HookFailed.color(StrideDayNight.night), dot.on(night))
    }

    @Test
    fun `the layout before the first unlock takes the light tokens`() {
        assertEquals(listOf(StrideDayNight.day.line, StrideDayNight.day.surface2, StrideDayNight.day.ink), first(day))
    }

    @Test
    fun `the layout before the first unlock takes the dark tokens`() {
        val tokens = StrideDayNight.night

        assertEquals(listOf(tokens.line, tokens.surface2, tokens.ink), first(night))
    }

    /** The border, the face and the title of the layout the launcher draws by itself, in the theme of [context]. */
    private fun first(context: Context): List<Color> {
        val border = LayoutInflater.from(context).inflate(R.layout.widget_title, FrameLayout(context), false)
        val face = (border as ViewGroup).getChildAt(0) as ViewGroup
        val title = WidgetDrawing.views(face).filterIsInstance<TextView>().single()
        return listOf(
            border.backgroundTintList?.defaultColor,
            face.backgroundTintList?.defaultColor,
            title.currentTextColor
        ).map { color -> color?.let(::Color) ?: Color.Unspecified }
    }

    private fun ColorProvider.on(context: Context): Color = getColor(context)

    private fun context(night: Int): Context {
        val app = ApplicationProvider.getApplicationContext<Context>()
        val configuration = Configuration(app.resources.configuration)
        configuration.uiMode = (configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK.inv()) or night
        return app.createConfigurationContext(configuration)
    }
}
