package com.stridelikeaboss.feature.settings

import androidx.annotation.StringRes
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.data.SettingsAccount
import com.stridelikeaboss.core.data.SettingsChange
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.AgentAvatar
import com.stridelikeaboss.core.designsystem.component.AgentAvatarContent
import com.stridelikeaboss.core.designsystem.component.StatusTone
import com.stridelikeaboss.core.designsystem.component.StrideNotice
import com.stridelikeaboss.core.designsystem.component.currentLocale
import com.stridelikeaboss.core.designsystem.component.textScaled
import com.stridelikeaboss.core.designsystem.component.wrapping
import com.stridelikeaboss.feature.settings.notify.NotifyOption
import com.stridelikeaboss.feature.settings.notify.QuietHours
import com.stridelikeaboss.feature.settings.notify.QuietHoursFootnote
import com.stridelikeaboss.feature.settings.notify.QuietHoursText
import com.stridelikeaboss.feature.settings.notify.quietHoursLine

/** The person and their Organization, read as one. */
@Composable
internal fun AccountRow(account: SettingsAccount) {
    ChoiceRow(Modifier.semantics(mergeDescendants = true) {}.testTag(SettingsTags.ACCOUNT), minHeight = 64.dp) {
        // The initials say the name again, so TalkBack reads the name alone.
        Box(Modifier.clearAndSetSemantics {}) {
            AgentAvatar(AgentAvatarContent(account.name, isPerson = true))
        }
        RowText(account.name, account.organization, Modifier.weight(1f), titleStyle = StrideTextStyles.targetName)
    }
}

/** The modes, the switches they preset, and the quiet hours. */
@Composable
internal fun NotificationGroups(state: SettingsUiState, actions: SettingsActions, clock: SettingsClock) {
    GroupHeading(stringResource(DesignR.string.settings_notify_me))
    Column(Modifier.selectableGroup()) {
        state.modes.forEach { mode ->
            ModeRow(mode, state.canChange, onChoose = { actions.change(SettingsChange.Mode(mode.mode)) })
        }
        if (state.showsCustom) CustomRow(state.canChange)
    }
    FieldProblem(state.noticeAt(SettingsField.MODES), actions.closeNotice)
    GroupHeading(stringResource(DesignR.string.settings_decisions))
    EventRows(state.decisions, state.canChange, actions.change)
    FieldProblem(state.noticeAt(SettingsField.DECISIONS), actions.closeNotice)
    GroupHeading(stringResource(DesignR.string.settings_updates))
    EventRows(state.updates, state.canChange, actions.change)
    FieldProblem(state.noticeAt(SettingsField.UPDATES), actions.closeNotice)
    state.quietHours?.let { hours -> QuietHoursGroup(state, hours, actions, clock) }
}

/** This device and its sign-out, with the way to the person's other devices. */
@Composable
internal fun DeviceGroup(state: SettingsUiState, actions: SettingsActions, clock: SettingsClock) {
    val locale = currentLocale()
    GroupHeading(stringResource(DesignR.string.settings_this_device))
    state.account?.let { account ->
        val day = remember(account.signedInAt, clock, locale) { clock.day(account.signedInAt, locale) }
        ChoiceRow(Modifier.semantics(mergeDescendants = true) {}.testTag(SettingsTags.DEVICE)) {
            RowIcon(R.drawable.ic_settings_phone, PHONE_ICON, StrideTheme.colors.ink3)
            RowText(account.device, stringResource(state.signedInText, day), Modifier.weight(1f))
        }
    }
    ChoiceRow(
        Modifier
            .clickable(enabled = state.canSignOut, role = Role.Button) { actions.open(SettingsDialog.SIGN_OUT) }
            .testTag(SettingsTags.SIGN_OUT)
    ) {
        Text(
            text = stringResource(state.signOutLabel),
            color = if (state.canSignOut) StrideTheme.colors.stBlocked else StrideTheme.colors.ink3,
            style = MaterialTheme.typography.labelLarge.wrapping()
        )
    }
    LinkRow(
        stringResource(DesignR.string.settings_manage_devices),
        actions.openDevices,
        Modifier.testTag(SettingsTags.DEVICES)
    )
}

/** The way to the privacy policy and to deleting the account, both on the web; Google Play asks for them in the app. */
@Composable
internal fun AccountGroup(actions: SettingsActions) {
    GroupHeading(stringResource(DesignR.string.settings_account))
    LinkRow(
        stringResource(DesignR.string.settings_privacy_policy),
        actions.openPrivacyPolicy,
        Modifier.testTag(SettingsTags.PRIVACY_POLICY)
    )
    LinkRow(
        stringResource(DesignR.string.settings_delete_account),
        actions.openDeleteAccount,
        Modifier.testTag(SettingsTags.DELETE_ACCOUNT)
    )
}

/** The board's `.group-h`. */
@Composable
private fun GroupHeading(text: String) {
    Text(
        text = text,
        color = StrideTheme.colors.strideOrangeInk,
        style = StrideTextStyles.noticeTitle.wrapping(),
        modifier = Modifier
            .padding(start = 16.dp, top = 16.dp, end = 16.dp, bottom = 4.dp)
            .semantics { heading() }
    )
}

@Composable
private fun ModeRow(mode: NotifyOption, enabled: Boolean, onChoose: () -> Unit) {
    RadioRow(
        title = stringResource(mode.title),
        detail = stringResource(mode.detail),
        chosen = mode.chosen,
        enabled = enabled,
        tap = Modifier
            .selectable(selected = mode.chosen, enabled = enabled, role = Role.RadioButton, onClick = onChoose)
            .testTag(SettingsTags.MODE)
    )
}

/** Says that the switches follow neither mode; it is no choice, so it takes no tap. */
@Composable
private fun CustomRow(enabled: Boolean) {
    RadioRow(
        title = stringResource(DesignR.string.settings_custom),
        detail = stringResource(DesignR.string.settings_custom_detail),
        chosen = true,
        enabled = enabled,
        tap = Modifier.semantics(mergeDescendants = true) {}.testTag(SettingsTags.CUSTOM)
    )
}

/** A radio button before its words, or under them at large text; its row takes the [tap]. */
@Composable
internal fun RadioRow(title: String, detail: String, chosen: Boolean, enabled: Boolean, tap: Modifier) {
    val words: @Composable (Modifier) -> Unit = { placed -> RowText(title, detail, placed, enabled) }
    if (SettingsLayout.stacks(LocalDensity.current.fontScale)) {
        ControlRow(tap, control = { RadioRing(chosen, enabled) }, words = words)
    } else {
        ChoiceRow(tap) {
            RadioRing(chosen, enabled)
            words(Modifier.weight(1f))
        }
    }
}

@Composable
private fun EventRows(events: List<SettingsEvent>, enabled: Boolean, change: (SettingsChange) -> Unit) {
    events.forEach { row ->
        ControlRow(
            tap = Modifier
                .toggleable(value = row.on, enabled = enabled, role = Role.Switch) { on ->
                    change(SettingsChange.Event(row.event, on))
                }
                .testTag(SettingsTags.EVENT),
            control = { RowSwitch(row.on, enabled) }
        ) { placed ->
            Row(placed, Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                Box(Modifier.size(textScaled(DOT)).background(row.dot(StrideTheme.colors), CircleShape))
                RowText(stringResource(row.title), stringResource(row.detail), Modifier.weight(1f), enabled)
            }
        }
    }
}

@Composable
private fun QuietHoursGroup(state: SettingsUiState, hours: QuietHours, actions: SettingsActions, clock: SettingsClock) {
    val enabled = state.canChange
    val line = quietHoursLine(hours, clock.is24Hour)
    Column(Modifier.fillMaxWidth().padding(top = 20.dp)) {
        ControlRow(
            tap = Modifier
                .toggleable(value = state.quietHoursOn, enabled = enabled, role = Role.Switch) { on ->
                    actions.change(SettingsChange.QuietHours(on, zone = null))
                }
                .testTag(SettingsTags.QUIET_HOURS),
            control = { RowSwitch(state.quietHoursOn, enabled) }
        ) { placed -> RowText(stringResource(DesignR.string.notify_quiet_hours), line, placed, enabled) }
        QuietHoursFootnote()
        FieldProblem(state.noticeAt(SettingsField.QUIET_HOURS), actions.closeNotice)
        if (state.quietHoursOn) QuietHoursRows(state, hours, actions, clock)
        LinkRow(
            stringResource(DesignR.string.settings_android_sounds),
            actions.openNotificationSettings,
            Modifier.testTag(SettingsTags.SOUNDS)
        )
    }
}

@Composable
private fun QuietHoursRows(state: SettingsUiState, hours: QuietHours, actions: SettingsActions, clock: SettingsClock) {
    val locale = currentLocale()
    val is24Hour = clock.is24Hour
    ValueRow(
        name = DesignR.string.settings_quiet_starts,
        value = remember(hours.start, locale, is24Hour) { QuietHoursText.time(hours.start, locale, is24Hour) },
        enabled = state.canChange,
        onOpen = { actions.open(SettingsDialog.STARTS) },
        modifier = Modifier.testTag(SettingsTags.STARTS)
    )
    FieldProblem(state.noticeAt(SettingsField.STARTS), actions.closeNotice)
    ValueRow(
        name = DesignR.string.settings_quiet_ends,
        value = remember(hours.end, locale, is24Hour) { QuietHoursText.time(hours.end, locale, is24Hour) },
        enabled = state.canChange,
        onOpen = { actions.open(SettingsDialog.ENDS) },
        modifier = Modifier.testTag(SettingsTags.ENDS)
    )
    FieldProblem(state.noticeAt(SettingsField.ENDS), actions.closeNotice)
    ValueRow(
        name = DesignR.string.settings_time_zone,
        value = remember(hours.zone, locale) { QuietHoursText.zone(hours.zone, locale) },
        enabled = state.canChange,
        onOpen = { actions.open(SettingsDialog.ZONE) },
        modifier = Modifier.testTag(SettingsTags.ZONE),
        valueStyle = StrideTextStyles.footnote,
        chevron = true
    )
    FieldProblem(state.noticeAt(SettingsField.ZONE), actions.closeNotice)
}

/** A row that opens what its [value] is changed in. */
@Composable
private fun ValueRow(
    @StringRes name: Int,
    value: String,
    enabled: Boolean,
    onOpen: () -> Unit,
    modifier: Modifier,
    valueStyle: TextStyle = StrideTextStyles.valueMono,
    chevron: Boolean = false
) {
    ControlRow(
        tap = modifier.clickable(enabled = enabled, role = Role.Button, onClick = onOpen),
        control = {
            Row(
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    text = value,
                    color = StrideTheme.colors.ink3,
                    style = valueStyle.wrapping(),
                    modifier = Modifier.weight(1f, fill = false)
                )
                if (chevron) RowIcon(R.drawable.ic_settings_chevron, LINK_ICON, StrideTheme.colors.ink3)
            }
        }
    ) { placed -> RowText(stringResource(name), null, placed, enabled) }
}

/** A row that leaves the app, which works offline and while nothing can be changed. */
@Composable
private fun LinkRow(text: String, onOpen: () -> Unit, modifier: Modifier) {
    ChoiceRow(modifier.clickable(role = Role.Button, onClick = onOpen)) {
        Text(
            text = text,
            color = StrideTheme.colors.strideOrangeInk,
            style = MaterialTheme.typography.bodyLarge.wrapping(),
            modifier = Modifier.weight(1f)
        )
        RowIcon(R.drawable.ic_settings_external, LINK_ICON, StrideTheme.colors.strideOrangeInk)
    }
}

/** Why the last change in the rows above was not saved, until it is closed or another change is made. */
@Composable
private fun FieldProblem(@StringRes text: Int?, onClose: () -> Unit) {
    if (text == null) return
    StrideNotice(
        text = stringResource(text),
        icon = DesignR.drawable.ic_warning,
        tone = StatusTone.Blocked,
        onClose = onClose,
        modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp).testTag(SettingsTags.NOTICE)
    )
}

private const val DOT = 7f
private const val LINK_ICON = 14f
private const val PHONE_ICON = 20f
