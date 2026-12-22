package com.stridelikeaboss.feature.agents

import androidx.annotation.StringRes
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.currentLocale
import com.stridelikeaboss.core.designsystem.component.wrapping

/**
 * One chip of the board's `.seg` on Android: its label with a count, if any,
 * beside it or, when [stacks], under it; the chosen one in orange. A chip that
 * [wraps] breaks its label to leave the count room, which one in a row that
 * scrolls, with no width of its own, cannot do.
 */
@Composable
internal fun SegmentChip(
    @StringRes label: Int,
    count: Int?,
    selected: Boolean,
    role: Role,
    onClick: () -> Unit,
    stacks: Boolean = false,
    wraps: Boolean = false
) {
    val colors = StrideTheme.colors
    val ink = if (selected) colors.strideOrangeInk else colors.ink2
    val locale = currentLocale()
    Surface(
        selected = selected,
        onClick = onClick,
        modifier = Modifier.semantics { this.role = role },
        shape = MaterialTheme.shapes.small,
        color = if (selected) colors.strideOrangeSoft else Color.Transparent,
        contentColor = ink,
        // The chosen chip keeps its border, drawn clear, so its padding stays the board's 12 plus the line.
        border = BorderStroke(LINE, if (selected) Color.Transparent else colors.lineInput)
    ) {
        val content: @Composable (Modifier) -> Unit = { labelModifier ->
            Text(stringResource(label), labelModifier, color = ink, style = StrideTextStyles.segment.wrapping())
            count?.let { number ->
                Text(
                    text = remember(number, locale) { SwitchLayout.count(number, locale) },
                    color = if (selected) colors.strideOrangeInk else colors.ink3,
                    style = StrideTextStyles.segmentCount
                )
            }
        }
        val padded = Modifier.defaultMinSize(minHeight = CHIP_HEIGHT).padding(horizontal = 12.dp + LINE)
        if (stacks) {
            Column(padded.padding(vertical = 4.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                content(Modifier)
            }
        } else {
            Row(
                padded,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
                verticalAlignment = Alignment.CenterVertically
            ) { content(if (wraps) Modifier.weight(1f, fill = false) else Modifier) }
        }
    }
}

private val CHIP_HEIGHT = 32.dp
private val LINE = 1.dp
