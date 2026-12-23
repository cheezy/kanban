package com.stridelikeaboss.feature.settings

import androidx.compose.foundation.layout.padding
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TimeInput
import androidx.compose.material3.TimePicker
import androidx.compose.material3.TimePickerDialog
import androidx.compose.material3.TimePickerLayoutType
import androidx.compose.material3.isInputValid
import androidx.compose.material3.rememberTimePickerState
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.data.SettingsChange
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.SheetTextButton
import com.stridelikeaboss.core.designsystem.component.wrapping
import java.time.LocalTime

/** What shows over Settings, if anything. */
@Composable
internal fun SettingsDialogs(state: SettingsUiState, actions: SettingsActions, clock: SettingsClock) {
    val hours = state.quietHours
    when (state.dialog) {
        SettingsDialog.STARTS -> if (hours != null) {
            TimeDialog(stringResource(DesignR.string.settings_quiet_starts), hours.start, clock, actions) { time ->
                actions.change(SettingsChange.Start(time))
            }
        }

        SettingsDialog.ENDS -> if (hours != null) {
            TimeDialog(stringResource(DesignR.string.settings_quiet_ends), hours.end, clock, actions) { time ->
                actions.change(SettingsChange.End(time))
            }
        }

        SettingsDialog.ZONE -> ZoneSheet(state, actions)

        SettingsDialog.SIGN_OUT -> SignOutDialog(actions)

        null -> Unit
    }
}

/** Material's time picker, on the person's 12- or 24-hour clock; the time is typed where a clock face would not fit. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun TimeDialog(
    title: String,
    time: LocalTime,
    clock: SettingsClock,
    actions: SettingsActions,
    onSave: (LocalTime) -> Unit
) {
    val picked = rememberTimePickerState(time.hour, time.minute, clock.is24Hour)
    val types = SettingsLayout.typesTime(
        LocalDensity.current.fontScale,
        LocalWindowInfo.current.containerDpSize.height
    )
    val save = @Composable {
        SheetTextButton(
            text = stringResource(DesignR.string.settings_time_save),
            onClick = {
                actions.closeDialog()
                onSave(LocalTime.of(picked.hour, picked.minute))
            },
            // lesson-ok: Material's own state of the open picker, which lives in this dialog and decides nothing of ours
            enabled = picked.isInputValid,
            modifier = Modifier.testTag(SettingsTags.TIME_SAVE)
        )
    }
    val cancel = @Composable {
        SheetTextButton(stringResource(DesignR.string.settings_cancel), onClick = actions.closeDialog)
    }
    if (types) {
        // The picker's own dialog is as narrow as its digits, which squeezed large buttons to a letter a line.
        AlertDialog(
            onDismissRequest = actions.closeDialog,
            title = { Text(title, style = LocalTextStyle.current.wrapping()) },
            text = { TimeInput(picked) },
            confirmButton = save,
            dismissButton = cancel,
            modifier = Modifier.testTag(SettingsTags.TIME_PICKER)
        )
    } else {
        TimePickerDialog(
            onDismissRequest = actions.closeDialog,
            title = {
                Text(
                    text = title,
                    color = StrideTheme.colors.ink2,
                    style = StrideTextStyles.fieldLabel.wrapping(),
                    modifier = Modifier.padding(bottom = 20.dp)
                )
            },
            confirmButton = save,
            dismissButton = cancel,
            modifier = Modifier.testTag(SettingsTags.TIME_PICKER)
        ) {
            // Beside the digits, as a wide window has it, the face stretches the dialog to the window's height.
            TimePicker(picked, layoutType = TimePickerLayoutType.Vertical)
        }
    }
}

/** Asks before a sign-out, which takes everything of the person off the device. */
@Composable
private fun SignOutDialog(actions: SettingsActions) {
    AlertDialog(
        onDismissRequest = actions.closeDialog,
        title = {
            Text(stringResource(DesignR.string.settings_sign_out_title), style = LocalTextStyle.current.wrapping())
        },
        text = {
            Text(
                text = stringResource(DesignR.string.settings_sign_out_message),
                style = MaterialTheme.typography.bodyMedium.wrapping()
            )
        },
        confirmButton = {
            TextButton(
                onClick = actions.signOut,
                colors = ButtonDefaults.textButtonColors(contentColor = StrideTheme.colors.stBlocked)
            ) {
                Text(
                    stringResource(DesignR.string.settings_sign_out_confirm),
                    style = StrideTextStyles.buttonText.wrapping()
                )
            }
        },
        dismissButton = {
            TextButton(onClick = actions.closeDialog) {
                Text(stringResource(DesignR.string.settings_cancel), style = StrideTextStyles.buttonText.wrapping())
            }
        }
    )
}
