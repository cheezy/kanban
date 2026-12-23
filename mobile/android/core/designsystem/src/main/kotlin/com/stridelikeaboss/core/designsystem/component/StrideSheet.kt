package com.stridelikeaboss.core.designsystem.component

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.BottomSheetDefaults
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.SheetValue
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.layout
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.offset
import androidx.compose.ui.zIndex
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme

/**
 * The design's Android `.sheet`: a 32 by 4 dp `--line-strong` grabber 18 dp
 * above and below, [title] alone on its row, then [content], 16 dp from each
 * side and 14 dp apart, over the board's `--scrim`. Below it is only the
 * system's navigation bar inset, which the board's 24 px `.safe-bottom` stands
 * for. It opens whole, never half way. While [canDismiss] is false, a drag or a
 * tap on the scrim leaves it open.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
public fun StrideSheet(
    title: String,
    onDismissRequest: () -> Unit,
    modifier: Modifier = Modifier,
    canDismiss: Boolean = true,
    containerColor: Color = BottomSheetDefaults.ContainerColor,
    content: @Composable ColumnScope.() -> Unit
) {
    val dismissible by rememberUpdatedState(canDismiss)
    // No PartiallyExpanded anchor: Material stops a sheet taller than half the
    // window at half, which left a long sheet's buttons below the fold.
    val sheetState = rememberBottomSheetState(
        initialValue = SheetValue.Hidden,
        enabledValues = OPEN_OR_HIDDEN,
        confirmValueChange = { target -> target != SheetValue.Hidden || dismissible }
    )
    ModalBottomSheet(
        onDismissRequest = onDismissRequest,
        modifier = modifier,
        sheetState = sheetState,
        containerColor = containerColor,
        scrimColor = MaterialTheme.colorScheme.scrim,
        dragHandle = {
            // Material's handle is the grabber with 22 dp above and below, which
            // TalkBack can press; 48 dp wide too, it is a 48 dp target each way.
            Box(Modifier.widthIn(min = MIN_TARGET), contentAlignment = Alignment.Center) {
                BottomSheetDefaults.DragHandle(
                    modifier = Modifier.offset(y = GRABBER_ABOVE - HANDLE_PADDING),
                    color = StrideTheme.colors.lineStrong
                )
            }
        }
    ) {
        Column(
            modifier = Modifier
                // Under the handle where the two overlap, so all 48 dp of the handle can be pressed.
                .zIndex(-1f)
                .underHandle((HANDLE_PADDING - GRABBER_ABOVE) + (HANDLE_PADDING - GRABBER_BELOW))
                .fillMaxWidth()
                .padding(horizontal = 16.dp),
            verticalArrangement = Arrangement.spacedBy(PARTS_GAP)
        ) {
            Text(
                text = title,
                style = MaterialTheme.typography.titleLarge.wrapping(),
                modifier = Modifier.semantics { heading() }
            )
            content()
        }
    }
}

/** What scrolls between a sheet's title and its buttons, so large text never pushes the buttons off the window. */
@Composable
public fun ColumnScope.SheetBody(content: @Composable ColumnScope.() -> Unit) {
    Column(
        modifier = Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()),
        verticalArrangement = Arrangement.spacedBy(PARTS_GAP),
        content = content
    )
}

/** A sheet's buttons at the end of their row, one under the other when large text leaves no room side by side. */
@Composable
public fun SheetButtons(content: @Composable () -> Unit) {
    FlowRow(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(BUTTONS_GAP, Alignment.End),
        verticalArrangement = Arrangement.spacedBy(BUTTONS_GAP),
        itemVerticalAlignment = Alignment.CenterVertically
    ) { content() }
}

/** The design's Android `.btn-text`: the accent's label, 48 dp tall and 20 dp at each side, and `ink-3` when off. */
@Composable
public fun SheetTextButton(text: String, onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true) {
    TextButton(
        onClick = onClick,
        enabled = enabled,
        modifier = modifier.heightIn(min = MIN_TARGET),
        colors = ButtonDefaults.textButtonColors(disabledContentColor = StrideTheme.colors.ink3),
        contentPadding = PaddingValues(horizontal = 20.dp)
    ) {
        Text(text = text, style = StrideTextStyles.buttonText.wrapping())
    }
}

/** Lays the content out [overlap] higher, under the handle above it, which leaves a full sheet that much more room. */
private fun Modifier.underHandle(overlap: Dp): Modifier = layout { measurable, constraints ->
    val up = overlap.roundToPx()
    val placeable = measurable.measure(constraints.offset(vertical = up))
    layout(placeable.width, placeable.height - up) { placeable.place(0, -up) }
}

private val MIN_TARGET = 48.dp
private val PARTS_GAP = 14.dp
private val BUTTONS_GAP = 8.dp

@OptIn(ExperimentalMaterial3Api::class)
private val OPEN_OR_HIDDEN = setOf(SheetValue.Hidden, SheetValue.Expanded)

/** Material's drag handle: 22 dp above and below its grabber. */
private val HANDLE_PADDING = 22.dp

/** The board's `.sheet` padding (8 dp) and `.grabber` top margin (10 dp). */
private val GRABBER_ABOVE = 18.dp

/** The board's `.grabber` bottom margin (4 dp) and the sheet's gap (14 dp). */
private val GRABBER_BELOW = 18.dp
