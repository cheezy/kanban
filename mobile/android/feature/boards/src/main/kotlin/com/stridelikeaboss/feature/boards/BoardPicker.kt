package com.stridelikeaboss.feature.boards

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.sizeIn
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideRadius
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.StatusTone
import com.stridelikeaboss.core.designsystem.component.TonePill
import com.stridelikeaboss.core.designsystem.component.textScaled
import com.stridelikeaboss.core.designsystem.component.wrapping

/**
 * The board's picker: the initials badge, the board's name with its Read-only
 * pill and its status line, and the chevron; a tap opens the menu of every
 * board under its group's heading, the chosen one ticked.
 */
@Composable
internal fun BoardPicker(
    picker: BoardPickerContent,
    menu: List<BoardMenuGroup>,
    menuOpen: Boolean,
    onOpenMenu: () -> Unit,
    onCloseMenu: () -> Unit,
    onChoose: (Int) -> Unit
) {
    // The menu spans the picker's width, as the board's 16 dp side margins draw it.
    BoxWithConstraints {
        PickerHeader(picker, onOpenMenu)
        DropdownMenu(
            expanded = menuOpen,
            onDismissRequest = onCloseMenu,
            modifier = Modifier.width(maxWidth).testTag(BoardsTags.MENU),
            shape = RoundedCornerShape(StrideRadius.xl),
            containerColor = StrideTheme.colors.surface,
            shadowElevation = MENU_SHADOW,
            border = BorderStroke(1.dp, StrideTheme.colors.line)
        ) {
            for (group in menu) {
                MenuGroup(group, onChoose)
            }
        }
    }
}

@Composable
private fun PickerHeader(picker: BoardPickerContent, onOpenMenu: () -> Unit) {
    val colors = StrideTheme.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(MaterialTheme.shapes.small)
            .clickable(
                onClickLabel = stringResource(DesignR.string.boards_choose),
                role = Role.Button,
                onClick = onOpenMenu
            )
            .testTag(BoardsTags.PICKER)
            .padding(vertical = 4.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Box(
            Modifier
                .sizeIn(minWidth = textScaled(BADGE), minHeight = textScaled(BADGE))
                .background(colors.stDoneSoft, RoundedCornerShape(BADGE_RADIUS)),
            contentAlignment = Alignment.Center
        ) {
            Text(picker.initials, color = colors.stDone, style = StrideTextStyles.boardBadge)
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                itemVerticalAlignment = Alignment.CenterVertically
            ) {
                Text(picker.name, color = colors.ink, style = StrideTextStyles.title.wrapping())
                if (picker.readOnly) {
                    TonePill(
                        stringResource(DesignR.string.boards_read_only),
                        StatusTone.Backlog,
                        Modifier.testTag(BoardsTags.READ_ONLY)
                    )
                }
            }
            Text(boardsString(picker.status), color = colors.ink3, style = StrideTextStyles.footnote.wrapping())
        }
        Icon(
            painterResource(R.drawable.ic_boards_chevron),
            contentDescription = null,
            tint = colors.ink3,
            modifier = Modifier.size(20.dp)
        )
    }
}

@Composable
private fun MenuGroup(group: BoardMenuGroup, onChoose: (Int) -> Unit) {
    val colors = StrideTheme.colors
    Text(
        text = boardsString(group.heading),
        color = colors.ink3,
        style = StrideTextStyles.menuHeading.wrapping(),
        modifier = Modifier
            .padding(start = 16.dp, top = 8.dp, end = 16.dp, bottom = 4.dp)
            .semantics { heading() }
    )
    for (row in group.rows) {
        DropdownMenuItem(
            text = { Text(row.name, color = colors.ink, style = StrideTextStyles.menuRow.wrapping()) },
            onClick = { onChoose(row.boardId) },
            modifier = Modifier
                .semantics {
                    role = Role.RadioButton
                    selected = row.chosen
                }.testTag(BoardsTags.MENU_ROW),
            leadingIcon = { MenuTick(row.chosen) },
            contentPadding = PaddingValues(horizontal = 16.dp)
        )
    }
}

/** The `.tick` column: 18 dp wide, ticked in orange beside the chosen board. */
@Composable
private fun MenuTick(chosen: Boolean) {
    Box(Modifier.width(TICK), contentAlignment = Alignment.Center) {
        if (chosen) {
            Icon(
                painterResource(R.drawable.ic_boards_tick),
                contentDescription = null,
                tint = StrideTheme.colors.strideOrangeInk,
                modifier = Modifier.size(TICK)
            )
        }
    }
}

private const val BADGE = 32f
private val BADGE_RADIUS = 8.dp
private val TICK = 18.dp
private val MENU_SHADOW = 8.dp
