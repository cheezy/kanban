package com.stridelikeaboss.feature.settings.notify

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.currentLocale
import com.stridelikeaboss.core.designsystem.component.wrapping
import com.stridelikeaboss.feature.settings.ChoiceRow
import com.stridelikeaboss.feature.settings.RadioRing
import com.stridelikeaboss.feature.settings.RowSwitch
import com.stridelikeaboss.feature.settings.RowText
import com.stridelikeaboss.feature.settings.SettingsClock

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
        QuietHoursFootnote()
    }
}

/** What quiet hours do to a push, under their switch here and in Settings. */
@Composable
internal fun QuietHoursFootnote() {
    Text(
        text = stringResource(DesignR.string.notify_quiet_hours_held),
        color = StrideTheme.colors.ink3,
        style = StrideTextStyles.footnote.wrapping(),
        modifier = Modifier.padding(start = 16.dp, end = 16.dp, bottom = 10.dp)
    )
}

/** The quiet hours as one line, on the clock and in the language the reader uses. */
@Composable
internal fun quietHoursLine(hours: QuietHours, is24Hour: Boolean): String {
    val locale = currentLocale()
    return stringResource(
        DesignR.string.notify_quiet_hours_detail,
        remember(hours.start, locale, is24Hour) { QuietHoursText.time(hours.start, locale, is24Hour) },
        remember(hours.end, locale, is24Hour) { QuietHoursText.time(hours.end, locale, is24Hour) },
        remember(hours.zone, locale) { QuietHoursText.zone(hours.zone, locale) }
    )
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
            detail = quietHoursLine(state.quietHours, SettingsClock.of(LocalContext.current).is24Hour),
            modifier = Modifier.weight(1f)
        )
        // Drawn enabled while the choices are saved, as the rows' words are.
        RowSwitch(on = state.quietHoursOn, enabled = true)
    }
}
