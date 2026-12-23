package com.stridelikeaboss.feature.review

import androidx.compose.material3.LocalContentColor
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.StrideColors
import com.stridelikeaboss.core.designsystem.StrideTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** The colours of a button's key cap, which no opacity fades. */
@RunWith(AndroidJUnit4::class)
class KeyCapColorsTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun `a cap on a button is the button's own label colour in light`() {
        assertCapIsTheLabel(darkTheme = false) { colors -> colors.surface }
    }

    @Test
    fun `a cap on a button is the button's own label colour in dark`() {
        assertCapIsTheLabel(darkTheme = true) { colors -> colors.surface }
    }

    @Test
    fun `a cap on a button that is off is ink-3, never faded`() {
        assertCapIsTheLabel(darkTheme = false) { colors -> colors.ink3 }
    }

    private fun assertCapIsTheLabel(darkTheme: Boolean, label: (StrideColors) -> Color) {
        lateinit var cap: KeyCapColors
        lateinit var expected: KeyCapColors
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) {
                val ink = label(StrideTheme.colors)
                expected = KeyCapColors(text = ink, edge = ink, fill = Color.Transparent)
                CompositionLocalProvider(LocalContentColor provides ink) { cap = KeyCapColors.onButton() }
            }
        }
        compose.waitForIdle()
        assertEquals(expected, cap)
    }
}
