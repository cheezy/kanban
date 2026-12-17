package com.stridelikeaboss.core.designsystem.component

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.StrideRadius
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import java.text.NumberFormat

/**
 * The Targets board's status tile: how many targets stand at [status], the
 * count in the status ink over its label on the status's soft fill. TalkBack
 * reads the two as one.
 */
@Composable
public fun StatusTile(status: TargetStatus, count: Int, modifier: Modifier = Modifier) {
    val colors = StrideTheme.colors
    val locale = currentLocale()
    val numbers = remember(locale) { NumberFormat.getIntegerInstance(locale) }
    Column(
        modifier =
            modifier
                .background(status.tone.fill(colors), RoundedCornerShape(StrideRadius.md))
                .padding(horizontal = 10.dp, vertical = 8.dp)
                .semantics(mergeDescendants = true) {},
        verticalArrangement = Arrangement.spacedBy(2.dp)
    ) {
        Text(
            text = numbers.format(count),
            color = status.tone.ink(colors),
            style = StrideTextStyles.tileCount.copy(fontFeatureSettings = TABULAR)
        )
        Text(text = stringResource(status.label), color = colors.ink2, style = StrideTextStyles.tileLabel.wrapping())
    }
}

private const val TABULAR = "tnum"
