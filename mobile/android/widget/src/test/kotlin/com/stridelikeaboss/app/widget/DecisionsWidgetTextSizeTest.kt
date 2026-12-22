package com.stridelikeaboss.app.widget

import android.util.TypedValue
import android.view.View
import android.widget.TextView
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** The widget at the phone's largest font size, and the measuring that decides it, with the system's real fonts. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h914dp-xhdpi")
class DecisionsWidgetTextSizeTest {
    @Test
    fun `at 100 percent the small widget shows everything`() {
        val face = face(WidgetSamples.SMALL, fontScale = 1f)

        assertTrue(face.showsLogo)
        assertEquals("1 review · 3 problems", face.note)
    }

    @Test
    fun `at 100 percent the medium widget shows three rows`() {
        val face = face(WidgetSamples.MEDIUM, fontScale = 1f)

        assertTrue(face.showsLogo)
        assertEquals(3, face.rows.size)
    }

    @Test
    fun `at 200 percent the small widget drops the logo and the note`() {
        val face = face(WidgetSamples.SMALL, fontScale = LARGEST)

        assertFalse(face.showsLogo)
        assertNull(face.note)
        assertEquals("5", face.count)
        assertTrue(face.showsHeading)
    }

    @Test
    fun `at 200 percent the medium widget drops the logo and shows fewer rows`() {
        val face = face(WidgetSamples.MEDIUM, fontScale = LARGEST)

        assertFalse(face.showsLogo)
        assertEquals(listOf("W2701"), face.rows.map { row -> row.identifier })
    }

    @Test
    fun `at 200 percent the smallest widget shows the count alone`() {
        val face = face(DpSize(110.dp, 110.dp), fontScale = LARGEST)

        assertEquals("5", face.count)
        assertFalse(face.showsHeading)
    }

    @Test
    fun `a wrapped text measures as tall as the launcher's TextView`() {
        RuntimeEnvironment.setFontScale(LARGEST)
        val context = WidgetSamples.context
        val density = context.resources.displayMetrics.density
        val type = DecisionsWidgetType.HEADING
        val drawn = TextView(context).apply {
            typeface = type.paint(context).typeface
            setTextSize(TypedValue.COMPLEX_UNIT_PX, type.paint(context).textSize)
            text = SENTENCE
            measure(
                View.MeasureSpec.makeMeasureSpec((WIDTH.value * density).toInt(), View.MeasureSpec.EXACTLY),
                View.MeasureSpec.UNSPECIFIED
            )
        }

        val measured = SystemWidgetMeasure(context).height(SENTENCE, type, WIDTH)

        assertTrue("the text wraps", drawn.lineCount > 1)
        // A TextView adds the font's own padding above the first line and below the last.
        assertEquals(drawn.measuredHeight / density, measured.value, 1f)
    }

    @Test
    fun `a text's width follows the font size`() {
        val measure = SystemWidgetMeasure(WidgetSamples.context)
        val before = measure.width("1234", DecisionsWidgetType.MEDIUM_COUNT)

        RuntimeEnvironment.setFontScale(LARGEST)

        val after = SystemWidgetMeasure(WidgetSamples.context).width("1234", DecisionsWidgetType.MEDIUM_COUNT)
        assertTrue("$after is no wider than $before", after > before)
    }

    private fun face(size: DpSize, fontScale: Float): DecisionsWidgetFace {
        RuntimeEnvironment.setFontScale(fontScale)
        return DecisionsWidgetFaces(WidgetSamples.context).face(WidgetSamples.data(), size)
    }

    private companion object {
        const val LARGEST = 2f
        const val SENTENCE = "Nothing is waiting on you. Your agents have what they need."
        val WIDTH = 138.dp
    }
}
