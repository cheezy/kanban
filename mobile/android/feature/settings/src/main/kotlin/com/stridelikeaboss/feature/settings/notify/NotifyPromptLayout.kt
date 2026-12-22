package com.stridelikeaboss.feature.settings.notify

import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/** How the prompt fits its window. */
internal object NotifyPromptLayout {
    /** As wide as the iPad's column, so a line stays readable on a tablet. */
    val MaxWidth: Dp = 640.dp

    /** From large text on, pinned buttons would hide the choices, so they follow them instead. */
    fun pinsButtons(fontScale: Float): Boolean = fontScale < LARGE_FONT_SCALE

    private const val LARGE_FONT_SCALE = 1.5f
}
