package com.stridelikeaboss.feature.settings

import androidx.annotation.DrawableRes
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchColors
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.textScaled
import com.stridelikeaboss.core.designsystem.component.wrapping

/** The board's Android `.li`, whose [tap] takes the whole row. */
@Composable
internal fun ChoiceRow(
    tap: Modifier,
    minHeight: Dp = 56.dp,
    sides: Dp = 16.dp,
    content: @Composable RowScope.() -> Unit
) {
    Row(
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .fillMaxWidth()
            .then(tap)
            .heightIn(min = minHeight)
            .padding(horizontal = sides, vertical = 12.dp),
        content = content
    )
}

/** A [ChoiceRow] of [words] and the [control] that ends it, which at large text goes under them. */
@Composable
internal fun ControlRow(tap: Modifier, control: @Composable () -> Unit, words: @Composable (Modifier) -> Unit) {
    val stacks = SettingsLayout.stacks(LocalDensity.current.fontScale)
    ChoiceRow(tap) {
        if (stacks) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                words(Modifier)
                control()
            }
        } else {
            words(Modifier.weight(1f))
            control()
        }
    }
}

/** A row's name over what it says. One that does not answer is `ink-3`, never faded. */
@Composable
internal fun RowText(
    title: String,
    detail: String?,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    titleStyle: TextStyle = MaterialTheme.typography.bodyLarge
) {
    Column(modifier) {
        Text(
            text = title,
            color = if (enabled) MaterialTheme.colorScheme.onSurface else StrideTheme.colors.ink3,
            style = titleStyle.wrapping()
        )
        if (detail != null) {
            Text(text = detail, color = StrideTheme.colors.ink3, style = StrideTextStyles.footnote.wrapping())
        }
    }
}

/** The board's `.radio`, a size and a dot Material's own radio button does not have. */
@Composable
internal fun RadioRing(chosen: Boolean, enabled: Boolean = true) {
    val chosenColor = if (enabled) StrideTheme.colors.strideOrangeInk else StrideTheme.colors.ink3
    val ring = if (chosen) chosenColor else StrideTheme.colors.lineInput
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier.size(textScaled(22f)).border(2.dp, ring, CircleShape)
    ) {
        if (chosen) Box(Modifier.size(textScaled(10f)).background(ring, CircleShape))
    }
}

/** The board's `.switch`, drawn only: its row takes the tap and reads the state. */
@Composable
internal fun RowSwitch(on: Boolean, enabled: Boolean) {
    Switch(checked = on, onCheckedChange = null, enabled = enabled, colors = switchColors())
}

@Composable
private fun switchColors(): SwitchColors = SwitchDefaults.colors(
    checkedTrackColor = StrideTheme.colors.strideOrangeInk,
    checkedBorderColor = Color.Transparent,
    checkedThumbColor = StrideTheme.colors.surface,
    uncheckedTrackColor = StrideTheme.colors.surfaceSunken,
    uncheckedBorderColor = StrideTheme.colors.lineInput,
    uncheckedThumbColor = StrideTheme.colors.ink3,
    disabledCheckedTrackColor = StrideTheme.colors.ink3,
    disabledCheckedBorderColor = Color.Transparent,
    disabledCheckedThumbColor = StrideTheme.colors.surface,
    disabledUncheckedTrackColor = StrideTheme.colors.surfaceSunken,
    disabledUncheckedBorderColor = StrideTheme.colors.lineInput,
    disabledUncheckedThumbColor = StrideTheme.colors.ink3
)

/** An icon beside a row's words, which say what it means. */
@Composable
internal fun RowIcon(@DrawableRes icon: Int, size: Float, tint: Color) {
    Icon(
        painter = painterResource(icon),
        contentDescription = null,
        tint = tint,
        modifier = Modifier.size(textScaled(size))
    )
}
