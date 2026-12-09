package com.stridelikeaboss.app.update

import androidx.compose.ui.unit.dp
import org.junit.Assert.assertEquals
import org.junit.Test

class UpdateRequiredWidthTest {
    @Test
    fun `the text runs to 400 dp at the default font scale`() {
        assertEquals(400.dp, updateRequiredWidth(1f))
        assertEquals(400.dp, updateRequiredWidth(1.3f))
    }

    @Test
    fun `the text runs wider from one and a half times the font scale`() {
        assertEquals(640.dp, updateRequiredWidth(1.5f))
        assertEquals(640.dp, updateRequiredWidth(2f))
    }
}
