package com.stridelikeaboss.feature.capture

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.data.CaptureKind
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideButtonDefaults
import com.stridelikeaboss.core.designsystem.StrideRadius
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.SheetTextButton
import com.stridelikeaboss.core.designsystem.component.StrideNotice
import com.stridelikeaboss.core.designsystem.component.StrideSheet
import com.stridelikeaboss.core.designsystem.component.textScaled
import com.stridelikeaboss.core.designsystem.component.wrapping

/** What the New task sheet sends back to its view model. */
internal class CaptureActions(
    val openMenu: () -> Unit,
    val closeMenu: () -> Unit,
    val chooseBoard: (Int) -> Unit,
    val chooseKind: (CaptureKind) -> Unit,
    val typeTitle: (String) -> Unit,
    val typeAbout: (String) -> Unit,
    val save: () -> Unit,
    val dismiss: () -> Unit,
    val closeNotice: () -> Unit,
    val reload: () -> Unit
)

/**
 * AndroidCapture's sheet: the board, Work or Defect, the title and a sentence
 * about it, then what the last load or save said, and Cancel and Save. The
 * form scrolls under the title at large text, the buttons stay at the foot, and
 * while a save is on its way the sheet stays open.
 */
@Composable
internal fun CaptureSheet(state: CaptureUiState, actions: CaptureActions) {
    StrideSheet(
        title = stringResource(DesignR.string.shell_new_task),
        onDismissRequest = actions.dismiss,
        canDismiss = state.canDismiss,
        modifier = Modifier.testTag(CaptureTags.SHEET)
    ) {
        CaptureForm(state, actions)
        CaptureButtons(state, actions)
    }
}

@Composable
private fun ColumnScope.CaptureForm(state: CaptureUiState, actions: CaptureActions) {
    Column(
        modifier = Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()),
        verticalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        BoardRow(state, actions)
        KindSegments(state.kinds, state.canEdit, actions.chooseKind)
        CaptureField(
            label = stringResource(DesignR.string.capture_title),
            value = state.title,
            onValueChange = actions.typeTitle,
            readOnly = state.readOnly,
            minLines = 1,
            modifier = Modifier.fillMaxWidth().testTag(CaptureTags.TITLE)
        )
        state.titleError?.let { error -> TitleError(error) }
        CaptureField(
            label = stringResource(DesignR.string.capture_about),
            value = state.about,
            onValueChange = actions.typeAbout,
            readOnly = state.readOnly,
            minLines = ABOUT_LINES,
            modifier = Modifier.fillMaxWidth().testTag(CaptureTags.ABOUT)
        )
        Dictate()
        CaptureMessages(state, actions)
    }
}

/**
 * The `.group`'s one `.li`: Board, then the chosen board and a chevron, which
 * wrap under the label when the text is large. A tap opens the board menu,
 * the Boards picker's, at the row's width.
 */
@Composable
private fun BoardRow(state: CaptureUiState, actions: CaptureActions) {
    val colors = StrideTheme.colors
    val chooseLabel = stringResource(DesignR.string.boards_choose)
    BoxWithConstraints {
        Surface(
            shape = RoundedCornerShape(StrideRadius.lg),
            color = MaterialTheme.colorScheme.surfaceContainerLow,
            modifier = Modifier.fillMaxWidth()
        ) {
            FlowRow(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable(
                        enabled = state.canPickBoard,
                        onClickLabel = chooseLabel,
                        role = Role.Button,
                        onClick = actions.openMenu
                    ).testTag(CaptureTags.BOARD)
                    .heightIn(min = ROW_HEIGHT)
                    .padding(horizontal = 16.dp, vertical = 12.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                itemVerticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    text = stringResource(DesignR.string.capture_board),
                    color = MaterialTheme.colorScheme.onSurface,
                    style = MaterialTheme.typography.bodyLarge.wrapping(),
                    modifier = Modifier.weight(1f)
                )
                Row(
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(
                        text = captureString(state.boardValue),
                        color = colors.ink2,
                        style = MaterialTheme.typography.bodyLarge.wrapping()
                    )
                    Icon(
                        painter = painterResource(R.drawable.ic_capture_chevron),
                        contentDescription = null,
                        tint = colors.ink3,
                        modifier = Modifier.size(textScaled(SMALL_ICON))
                    )
                }
            }
        }
        BoardMenu(state, actions, Modifier.width(maxWidth))
    }
}

@Composable
private fun BoardMenu(state: CaptureUiState, actions: CaptureActions, modifier: Modifier) {
    val colors = StrideTheme.colors
    DropdownMenu(
        expanded = state.menuOpen,
        onDismissRequest = actions.closeMenu,
        modifier = modifier.testTag(CaptureTags.MENU),
        shape = RoundedCornerShape(StrideRadius.xl),
        containerColor = colors.surface,
        shadowElevation = MENU_SHADOW,
        border = BorderStroke(1.dp, colors.line)
    ) {
        for (section in state.sections) {
            Text(
                text = captureString(section.heading),
                color = colors.ink3,
                style = StrideTextStyles.menuHeading,
                modifier = Modifier
                    .padding(start = 16.dp, top = 8.dp, end = 16.dp, bottom = 4.dp)
                    .semantics { heading() }
            )
            for (row in section.rows) {
                DropdownMenuItem(
                    text = { Text(row.name, color = colors.ink, style = StrideTextStyles.menuRow) },
                    onClick = { actions.chooseBoard(row.boardId) },
                    modifier = Modifier
                        .semantics {
                            role = Role.RadioButton
                            selected = row.chosen
                        }.testTag(CaptureTags.MENU_ROW),
                    leadingIcon = { MenuTick(row.chosen) },
                    contentPadding = PaddingValues(horizontal = 16.dp)
                )
            }
        }
    }
}

/** The `.tick` column: 18 dp wide, ticked in orange beside the chosen board. */
@Composable
private fun MenuTick(chosen: Boolean) {
    Box(Modifier.width(TICK), contentAlignment = Alignment.Center) {
        if (chosen) {
            Icon(
                painter = painterResource(R.drawable.ic_capture_tick),
                contentDescription = null,
                tint = StrideTheme.colors.strideOrangeInk,
                modifier = Modifier.size(TICK)
            )
        }
    }
}

/** The Android `.seg`: Work and Defect, 32 dp tall in a 48 dp target, the chosen one orange. */
@Composable
private fun KindSegments(kinds: List<CaptureKindChip>, enabled: Boolean, onChoose: (CaptureKind) -> Unit) {
    val typeLabel = stringResource(DesignR.string.capture_type)
    Row(
        modifier = Modifier
            .selectableGroup()
            .semantics { contentDescription = typeLabel }
            .testTag(CaptureTags.KIND),
        horizontalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        for (chip in kinds) {
            KindSegment(chip, enabled, onChoose)
        }
    }
}

@Composable
private fun KindSegment(chip: CaptureKindChip, enabled: Boolean, onChoose: (CaptureKind) -> Unit) {
    val colors = StrideTheme.colors
    val ink = if (chip.selected) colors.strideOrangeInk else colors.ink2
    Surface(
        selected = chip.selected,
        onClick = { onChoose(chip.kind) },
        enabled = enabled,
        shape = MaterialTheme.shapes.small,
        color = if (chip.selected) colors.strideOrangeSoft else MaterialTheme.colorScheme.surfaceContainerLow,
        contentColor = ink,
        border = if (chip.selected) null else BorderStroke(1.dp, colors.lineInput),
        modifier = Modifier.semantics { role = Role.RadioButton }
    ) {
        Box(
            modifier = Modifier.heightIn(min = textScaled(SEGMENT_HEIGHT)).padding(horizontal = 12.dp),
            contentAlignment = Alignment.Center
        ) {
            Text(text = stringResource(chip.label), color = ink, style = StrideTextStyles.segment.wrapping())
        }
    }
}

/**
 * The Android `.input` under its label, on the card colour with 4 dp corners
 * and 14 by 16 dp inside. The label is drawn inside the field's node, so
 * TalkBack reads it as the field's label, once.
 */
@Composable
private fun CaptureField(
    label: String,
    value: String,
    onValueChange: (String) -> Unit,
    readOnly: Boolean,
    minLines: Int,
    modifier: Modifier
) {
    val interaction = remember { MutableInteractionSource() }
    val scheme = MaterialTheme.colorScheme
    val colors = OutlinedTextFieldDefaults.colors(
        focusedContainerColor = scheme.surfaceContainerLow,
        unfocusedContainerColor = scheme.surfaceContainerLow
    )
    val shape = MaterialTheme.shapes.extraSmall
    BasicTextField(
        value = value,
        onValueChange = onValueChange,
        readOnly = readOnly,
        minLines = minLines,
        textStyle = MaterialTheme.typography.bodyLarge.merge(color = scheme.onSurface),
        cursorBrush = SolidColor(scheme.primary),
        interactionSource = interaction,
        modifier = modifier
    ) { field ->
        Column(modifier = Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(text = label, color = StrideTheme.colors.ink2, style = StrideTextStyles.fieldLabel.wrapping())
            // A Column lets its children shrink; the box keeps the field the sheet's full width.
            Box(modifier = Modifier.fillMaxWidth(), propagateMinConstraints = true) {
                OutlinedTextFieldDefaults.DecorationBox(
                    value = value,
                    innerTextField = field,
                    enabled = true,
                    singleLine = false,
                    visualTransformation = VisualTransformation.None,
                    interactionSource = interaction,
                    colors = colors,
                    contentPadding = PaddingValues(horizontal = 16.dp, vertical = 14.dp),
                    container = {
                        OutlinedTextFieldDefaults.Container(
                            enabled = true,
                            isError = false,
                            interactionSource = interaction,
                            colors = colors,
                            shape = shape
                        )
                    }
                )
            }
        }
    }
}

/** The server's reason the title was refused, in `st-blocked` under the field, announced when it appears. */
@Composable
private fun TitleError(error: String) {
    Text(
        text = error,
        color = StrideTheme.colors.stBlocked,
        style = MaterialTheme.typography.bodySmall.wrapping(),
        modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite }.testTag(CaptureTags.TITLE_ERROR)
    )
}

/** The `.row.meta` hint: the keyboard's own microphone, which needs nothing of the app's. */
@Composable
private fun Dictate() {
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(
            painter = painterResource(R.drawable.ic_capture_mic),
            contentDescription = null,
            tint = StrideTheme.colors.ink3,
            modifier = Modifier.size(textScaled(SMALL_ICON))
        )
        Text(
            text = stringResource(DesignR.string.capture_dictate),
            color = StrideTheme.colors.ink3,
            style = StrideTextStyles.footnote.wrapping()
        )
    }
}

/** No board to save to, why Save waits, why no board came, and what the last save did. */
@Composable
private fun CaptureMessages(state: CaptureUiState, actions: CaptureActions) {
    state.noBoardsLine?.let { line -> MessageLine(line, CaptureTags.NO_BOARDS) }
    state.offlineLine?.let { line -> MessageLine(line, CaptureTags.OFFLINE) }
    state.loadProblem?.let { problem ->
        StrideNotice(
            text = stringResource(problem.text),
            icon = problem.icon,
            tone = problem.tone,
            modifier = Modifier.testTag(CaptureTags.LOAD_PROBLEM),
            action = reloadAction(problem.reloads, actions.reload)
        )
    }
    state.notice?.let { notice ->
        StrideNotice(
            text = captureString(notice.text),
            icon = notice.icon,
            tone = notice.tone,
            modifier = Modifier.testTag(CaptureTags.NOTICE),
            onClose = actions.closeNotice
        )
    }
}

private fun reloadAction(reloads: Boolean, onReload: () -> Unit): (@Composable () -> Unit)? = if (reloads) {
    { ReloadButton(onReload) }
} else {
    null
}

@Composable
private fun MessageLine(text: Int, tag: String) {
    Text(
        text = stringResource(text),
        color = StrideTheme.colors.ink2,
        style = StrideTextStyles.footnote.wrapping(),
        modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite }.testTag(tag)
    )
}

/** Cancel, or Close after a save, and Save at the row's end; Save is the main `.btn-primary`, dashed while it waits. */
@Composable
private fun CaptureButtons(state: CaptureUiState, actions: CaptureActions) {
    FlowRow(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End),
        verticalArrangement = Arrangement.spacedBy(8.dp),
        itemVerticalAlignment = Alignment.CenterVertically
    ) {
        SheetTextButton(
            text = stringResource(state.dismissLabel),
            onClick = actions.dismiss,
            enabled = state.canDismiss,
            modifier = Modifier.testTag(CaptureTags.CANCEL)
        )
        DisabledLook(state.canSave) {
            Button(
                onClick = actions.save,
                enabled = state.canSave,
                shape = CircleShape,
                colors = StrideButtonDefaults.mainColors(),
                contentPadding = PaddingValues(horizontal = 20.dp),
                modifier = Modifier.pill(state.canSave, BUTTON_HEIGHT).testTag(CaptureTags.SAVE)
            ) {
                Text(
                    text = stringResource(DesignR.string.capture_save),
                    style = MaterialTheme.typography.labelLarge.wrapping()
                )
            }
        }
    }
}

private const val ABOUT_LINES = 4
private const val SEGMENT_HEIGHT = 32f
private const val SMALL_ICON = 14f
private val ROW_HEIGHT = 56.dp
private val TICK = 18.dp
private val MENU_SHADOW = 8.dp
private val BUTTON_HEIGHT = 48.dp
