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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme

/**
 * The design's `.pill` (and `.blocks`): a capsule of status ink on its soft
 * fill whose text says the state, so nothing rests on colour. The design's
 * 11.5 px is drawn in footnote, the smallest style (there is no caption
 * style), made semibold as the design's 600.
 */
@Composable
internal fun TonePill(text: String, tone: StatusTone, modifier: Modifier = Modifier) {
    val colors = StrideTheme.colors
    Box(
        modifier =
            modifier
                .heightIn(min = textScaled(PILL_HEIGHT))
                .background(tone.fill(colors), CircleShape)
                .padding(horizontal = 7.dp),
        contentAlignment = Alignment.Center
    ) {
        Text(
            text = text,
            color = tone.ink(colors),
            style = StrideTextStyles.footnote.copy(fontWeight = FontWeight.SemiBold).wrapping()
        )
    }
}

private const val PILL_HEIGHT = 20f
