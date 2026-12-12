package com.stridelikeaboss.core.designsystem.component

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme

/**
 * The design's `.pill` (and `.blocks`): a capsule of status ink on its soft
 * fill whose text says the state, so nothing rests on colour, in the
 * generated `pill` style: the design's 11.5 at 600.
 */
@Composable
public fun TonePill(text: String, tone: StatusTone, modifier: Modifier = Modifier) {
    ToneCapsule(text, tone, StrideTextStyles.pill, 7.dp, modifier)
}

/** The design's `.flagchip`: a file row's "flagged", 11 at 600 on the blocked fill, 6 dp each side. */
@Composable
public fun FlagChip(text: String, modifier: Modifier = Modifier) {
    ToneCapsule(text, StatusTone.Blocked, StrideTextStyles.flagChip, 6.dp, modifier)
}

@Composable
private fun ToneCapsule(text: String, tone: StatusTone, style: TextStyle, inset: Dp, modifier: Modifier) {
    val colors = StrideTheme.colors
    Box(
        modifier =
            modifier
                .heightIn(min = textScaled(PILL_HEIGHT))
                .background(tone.fill(colors), CircleShape)
                .padding(horizontal = inset),
        contentAlignment = Alignment.Center
    ) {
        Text(text = text, color = tone.ink(colors), style = style.wrapping())
    }
}

private const val PILL_HEIGHT = 20f
