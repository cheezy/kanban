package com.stridelikeaboss.feature.settings

import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/** How Settings fits its window. */
internal object SettingsLayout {
    /** As wide as the iPad's column, so a line stays readable on a tablet. */
    val MaxWidth: Dp = 640.dp

    /** From large text on, a check, a switch or a value goes under its label, which needs the row's width. */
    fun stacks(fontScale: Float): Boolean = fontScale >= LARGE_FONT_SCALE

    /** Whether a time is typed: the clock face needs a tall window, and its numbers do not grow with the text. */
    fun typesTime(fontScale: Float, windowHeight: Dp): Boolean = stacks(fontScale) || windowHeight < DIAL_HEIGHT

    private const val LARGE_FONT_SCALE = 1.5f

    /** Material's clock face, title and buttons, with room to tap outside them. */
    private val DIAL_HEIGHT = 600.dp
}
