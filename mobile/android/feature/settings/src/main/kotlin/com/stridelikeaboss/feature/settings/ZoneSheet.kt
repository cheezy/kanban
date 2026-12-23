package com.stridelikeaboss.feature.settings

import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.data.SettingsChange
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.SheetTextButton
import com.stridelikeaboss.core.designsystem.component.StrideSheet
import com.stridelikeaboss.core.designsystem.component.currentLocale
import com.stridelikeaboss.core.designsystem.component.wrapping

/** The time zones under a search field; choosing one saves it and closes the sheet, and Close leaves it as it was. */
@Composable
internal fun ZoneSheet(state: SettingsUiState, actions: SettingsActions) {
    val locale = currentLocale()
    var query by rememberSaveable { mutableStateOf("") }
    LaunchedEffect(query, locale) { actions.searchZones(query, locale) }
    StrideSheet(stringResource(DesignR.string.settings_time_zone), onDismissRequest = actions.closeDialog) {
        SearchField(query, onQuery = { typed -> query = typed })
        state.noZones?.let { searched ->
            Text(
                text = stringResource(DesignR.string.settings_time_zone_none, searched),
                color = StrideTheme.colors.ink2,
                style = MaterialTheme.typography.bodyLarge.wrapping(),
                modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite }
            )
        }
        LazyColumn(Modifier.weight(1f).selectableGroup().testTag(SettingsTags.ZONE_LIST)) {
            items(state.zoneChoices, key = { zone -> zone.id }) { zone ->
                val chosen = state.isChosen(zone)
                ChoiceRow(
                    Modifier
                        .selectable(selected = chosen, role = Role.RadioButton) {
                            actions.closeDialog()
                            actions.change(SettingsChange.Zone(zone.id))
                        }
                        .testTag(SettingsTags.ZONE_CHOICE),
                    // The sheet's own 16 dp are the row's sides.
                    sides = 0.dp
                ) {
                    RadioRing(chosen)
                    RowText(zone.city, zone.name, Modifier.weight(1f))
                }
            }
        }
        Row(Modifier.fillMaxWidth().imePadding(), horizontalArrangement = Arrangement.End) {
            SheetTextButton(stringResource(DesignR.string.shell_close), onClick = actions.closeDialog)
        }
    }
}

/** The search field, its label drawn inside its decoration, so TalkBack reads both as one field. */
@Composable
private fun SearchField(query: String, onQuery: (String) -> Unit) {
    val interaction = remember { MutableInteractionSource() }
    val scheme = MaterialTheme.colorScheme
    val colors = OutlinedTextFieldDefaults.colors(
        focusedContainerColor = scheme.surface,
        unfocusedContainerColor = scheme.surface
    )
    BasicTextField(
        value = query,
        onValueChange = onQuery,
        singleLine = true,
        textStyle = MaterialTheme.typography.bodyLarge.merge(color = scheme.onSurface),
        cursorBrush = SolidColor(scheme.primary),
        interactionSource = interaction,
        modifier = Modifier.testTag(SettingsTags.ZONE_SEARCH)
    ) { field ->
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(
                text = stringResource(DesignR.string.settings_time_zone_search),
                color = StrideTheme.colors.ink2,
                style = StrideTextStyles.fieldLabel.wrapping()
            )
            // A Column lets its children shrink; the box keeps the field the sheet's full width.
            Box(Modifier.fillMaxWidth(), propagateMinConstraints = true) {
                OutlinedTextFieldDefaults.DecorationBox(
                    value = query,
                    innerTextField = field,
                    enabled = true,
                    singleLine = true,
                    visualTransformation = VisualTransformation.None,
                    interactionSource = interaction,
                    placeholder = {
                        Text(
                            text = stringResource(DesignR.string.settings_time_zone_search_prompt),
                            color = StrideTheme.colors.ink3,
                            style = MaterialTheme.typography.bodyLarge.wrapping()
                        )
                    },
                    colors = colors,
                    contentPadding = PaddingValues(horizontal = 16.dp, vertical = 14.dp),
                    container = {
                        OutlinedTextFieldDefaults.Container(
                            enabled = true,
                            isError = false,
                            interactionSource = interaction,
                            colors = colors,
                            shape = MaterialTheme.shapes.extraSmall
                        )
                    }
                )
            }
        }
    }
}
