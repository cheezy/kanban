package com.stridelikeaboss.feature.settings.notify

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
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.currentLocale
import com.stridelikeaboss.core.designsystem.component.textScaled
import com.stridelikeaboss.core.designsystem.component.wrapping

/** The board's `.group`: which events notify, the quiet hours, and what they hold back. */
@Composable
internal fun NotifyChoices(state: NotifyPromptUiState, actions: NotifyPromptActions, modifier: Modifier = Modifier) {
    Column(modifier.fillMaxWidth()) {
        Column(Modifier.selectableGroup()) {
            state.options.forEach { option ->
                OptionRow(option, enabled = state.canAnswer, onChoose = { actions.choose(option.mode) })
            }
        }
        QuietHoursRow(state, actions.setQuietHours)
        Text(
            text = stringResource(DesignR.string.notify_quiet_hours_held),
            color = StrideTheme.colors.ink3,
            style = StrideTextStyles.footnote.wrapping(),
            modifier = Modifier.padding(start = 16.dp, end = 16.dp, bottom = 10.dp)
        )
    }
}

/** One Radio button node for TalkBack: its ring is only drawn. */
@Composable
private fun OptionRow(option: NotifyOption, enabled: Boolean, onChoose: () -> Unit) {
    ChoiceRow(
        Modifier
            .selectable(selected = option.chosen, enabled = enabled, role = Role.RadioButton, onClick = onChoose)
            .testTag(NotifyTags.OPTION)
    ) {
        RadioRing(option.chosen)
        RowText(stringResource(option.title), stringResource(option.detail), Modifier.weight(1f))
    }
}

/** One Switch node for TalkBack, named by the label and the hours. */
@Composable
private fun QuietHoursRow(state: NotifyPromptUiState, onChange: (Boolean) -> Unit) {
    val locale = currentLocale()
    val hours = state.quietHours
    ChoiceRow(
        Modifier
            .toggleable(
                value = state.quietHoursOn,
                enabled = state.canAnswer,
                role = Role.Switch,
                onValueChange = onChange
            )
            .testTag(NotifyTags.QUIET_HOURS)
    ) {
        RowText(
            title = stringResource(DesignR.string.notify_quiet_hours),
            detail = stringResource(
                DesignR.string.notify_quiet_hours_detail,
                remember(hours.start, locale) { QuietHoursText.time(hours.start, locale) },
                remember(hours.end, locale) { QuietHoursText.time(hours.end, locale) },
                remember(hours.zone, locale) { QuietHoursText.zone(hours.zone, locale) }
            ),
            modifier = Modifier.weight(1f)
        )
        Switch(
            checked = state.quietHoursOn,
            onCheckedChange = null,
            colors = SwitchDefaults.colors(
                checkedTrackColor = StrideTheme.colors.strideOrangeInk,
                checkedBorderColor = Color.Transparent,
                checkedThumbColor = StrideTheme.colors.surface,
                uncheckedTrackColor = StrideTheme.colors.surfaceSunken,
                uncheckedBorderColor = StrideTheme.colors.lineInput,
                uncheckedThumbColor = StrideTheme.colors.ink3
            )
        )
    }
}

/** The board's Android `.li`, whose [tap] takes the whole row. */
@Composable
private fun ChoiceRow(tap: Modifier, content: @Composable RowScope.() -> Unit) {
    Row(
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .fillMaxWidth()
            .then(tap)
            .heightIn(min = 56.dp)
            .padding(horizontal = 16.dp, vertical = 12.dp),
        content = content
    )
}

@Composable
private fun RowText(title: String, detail: String, modifier: Modifier = Modifier) {
    Column(modifier) {
        Text(
            text = title,
            color = MaterialTheme.colorScheme.onSurface,
            style = MaterialTheme.typography.bodyLarge.wrapping()
        )
        Text(text = detail, color = StrideTheme.colors.ink3, style = StrideTextStyles.footnote.wrapping())
    }
}

/** The board's `.radio`, a size and a dot Material's own radio button does not have. */
@Composable
private fun RadioRing(chosen: Boolean) {
    val ring = if (chosen) StrideTheme.colors.strideOrangeInk else StrideTheme.colors.lineInput
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier.size(textScaled(22f)).border(2.dp, ring, CircleShape)
    ) {
        if (chosen) Box(Modifier.size(textScaled(10f)).background(ring, CircleShape))
    }
}
