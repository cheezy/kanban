package com.stridelikeaboss.app.widget

import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.app.widget.DecisionsWidgetLayout.MEDIUM
import com.stridelikeaboss.app.widget.DecisionsWidgetLayout.SMALL
import com.stridelikeaboss.core.designsystem.component.DecisionKind
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Which layout a size gets and what goes first when it is too low, with texts
 * of a fixed height, so each step is one dp from the next. The border and the
 * padding take 34 dp of a size.
 */
@RunWith(AndroidJUnit4::class)
class DecisionsWidgetFitTest {
    private val measure = FixedMeasure()
    private val fit = DecisionsWidgetFit(measure)

    private val small = DecisionsWidgetFace(SMALL, HEADING, count = "5", note = "note")
    private val medium = DecisionsWidgetFace(MEDIUM, HEADING, count = "5", rows = listOf(row(1), row(2), row(3)))

    @Test
    fun `a size between small and medium takes the small layout`() {
        assertEquals(SMALL, DecisionsWidgetFit.layout(DpSize(200.dp, 164.dp)))
    }

    @Test
    fun `a size one dp under medium stays small`() {
        assertEquals(SMALL, DecisionsWidgetFit.layout(DpSize(249.dp, 172.dp)))
        assertEquals(MEDIUM, DecisionsWidgetFit.layout(DpSize(250.dp, 172.dp)))
    }

    @Test
    fun `a tall narrow widget stays small`() {
        assertEquals(SMALL, DecisionsWidgetFit.layout(DpSize(110.dp, 600.dp)))
    }

    @Test
    fun `a wide low widget is medium`() {
        assertEquals(MEDIUM, DecisionsWidgetFit.layout(DpSize(700.dp, 110.dp)))
    }

    @Test
    fun `the artboard's heights are among the sizes the launcher picks from`() {
        assertTrue(DecisionsWidgetFit.SIZES.containsAll(listOf(DpSize(150.dp, 164.dp), DpSize(320.dp, 172.dp))))
    }

    @Test
    fun `no more sizes are drawn ahead than Android takes`() {
        assertEquals(16, DecisionsWidgetFit.SIZES.size)
    }

    @Test
    fun `small shows everything where it just fits`() {
        assertEquals(small, fit.fit(small, small(136)))
    }

    @Test
    fun `a small widget one dp too low drops the logo first`() {
        assertEquals(small.copy(showsLogo = false), fit.fit(small, small(135)))
    }

    @Test
    fun `a lower small widget drops the note next`() {
        assertEquals("the note just fits", "note", fit.fit(small, small(114)).note)

        assertEquals(small.copy(showsLogo = false, note = null), fit.fit(small, small(113)))
    }

    @Test
    fun `the lowest small widget keeps the count alone`() {
        assertTrue("the label just fits", fit.fit(small, small(94)).showsHeading)

        assertEquals(small.copy(showsLogo = false, note = null, showsHeading = false), fit.fit(small, small(93)))
        assertEquals("5", fit.fit(small, small(1)).count)
    }

    @Test
    fun `a small widget with no count keeps its title`() {
        val signedOut = DecisionsWidgetFace(SMALL, HEADING, note = "note")

        assertEquals(signedOut.copy(showsLogo = false, note = null), fit.fit(signedOut, small(1)))
    }

    @Test
    fun `medium shows its three rows where they just fit`() {
        assertEquals(medium, fit.fit(medium, medium(185)))
    }

    @Test
    fun `a lower medium widget shows fewer rows`() {
        assertEquals(medium.copy(showsLogo = false, rows = medium.rows.take(2)), fit.fit(medium, medium(184)))
        assertEquals(1, fit.fit(medium, medium(147)).rows.size)
        assertEquals(0, fit.fit(medium, medium(110)).rows.size)
    }

    @Test
    fun `the lowest medium widget keeps its title and count`() {
        assertEquals(medium.copy(showsLogo = false, rows = emptyList()), fit.fit(medium, medium(1)))
    }

    @Test
    fun `medium drops its note before a row`() {
        val stale = medium.copy(note = "note", rows = medium.rows.take(2))

        assertEquals(stale, fit.fit(stale, medium(176)))
        assertEquals(stale.copy(showsLogo = false, note = null), fit.fit(stale, medium(175)))
    }

    @Test
    fun `the medium title has the room the logo and the count leave`() {
        fit.fit(medium, medium(185))

        // 250 less 34 of inset, the logo's 22 and 8, and the count's 8 and 10.
        assertEquals(168.dp, measure.headingWidth)
    }

    private fun small(height: Int) = DpSize(150.dp, height.dp)

    private fun medium(height: Int) = DpSize(250.dp, height.dp)

    private fun row(number: Int) =
        DecisionsWidgetRow(DecisionKind.Review, "W$number", "Review", DecisionsWidgetEntry.OPEN_NOW)

    /** A count 40 dp tall and 10 dp wide, and each other text 20 dp tall. */
    private class FixedMeasure : DecisionsWidgetMeasure {
        var headingWidth: Dp? = null

        override fun height(text: String, type: DecisionsWidgetType, width: Dp): Dp {
            if (text == HEADING && headingWidth == null) headingWidth = width
            return if (type == DecisionsWidgetType.SMALL_COUNT || type == DecisionsWidgetType.MEDIUM_COUNT) {
                40.dp
            } else {
                20.dp
            }
        }

        override fun width(text: String, type: DecisionsWidgetType): Dp = 10.dp
    }

    private companion object {
        const val HEADING = "Waiting on you"
    }
}
