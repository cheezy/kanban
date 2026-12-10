package com.stridelikeaboss.app.signin

import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.font.FontWeight
import org.junit.Assert.assertEquals
import org.junit.Test

class MarkedTextTest {
    private val lead = SpanStyle(fontWeight = FontWeight.SemiBold)

    private fun span(start: Int, end: Int) = AnnotatedString.Range(lead, start, end)

    @Test
    fun `the marked first words are styled and the markers go`() {
        val text = markedText("**Review** what an agent finished.", lead)

        assertEquals("Review what an agent finished.", text.text)
        assertEquals(listOf(span(0, 6)), text.spanStyles)
    }

    @Test
    fun `marked words in the middle are styled where they stand`() {
        val text = markedText("Agents **review** first.", lead)

        assertEquals("Agents review first.", text.text)
        assertEquals(listOf(span(7, 13)), text.spanStyles)
    }

    @Test
    fun `every marked pair is styled`() {
        val text = markedText("**One** and **two**", lead)

        assertEquals("One and two", text.text)
        assertEquals(listOf(span(0, 3), span(8, 11)), text.spanStyles)
    }

    @Test
    fun `a string with no marker reads plain`() {
        val text = markedText("Keep Ready full.", lead)

        assertEquals("Keep Ready full.", text.text)
        assertEquals(emptyList<AnnotatedString.Range<SpanStyle>>(), text.spanStyles)
    }

    @Test
    fun `a marker with no partner is dropped and its words read plain`() {
        val text = markedText("**Review what an agent finished.", lead)

        assertEquals("Review what an agent finished.", text.text)
        assertEquals(emptyList<AnnotatedString.Range<SpanStyle>>(), text.spanStyles)
    }

    @Test
    fun `a third marker with no partner leaves the first pair styled`() {
        val text = markedText("**One** and **two", lead)

        assertEquals("One and two", text.text)
        assertEquals(listOf(span(0, 3)), text.spanStyles)
    }
}
