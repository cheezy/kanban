package com.stridelikeaboss.app

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.BottomSheetDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.layout
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme

/**
 * The New task sheet, a placeholder until the capture task fills it, as the
 * AndroidCapture board draws its `.sheet`: `--surface`, which is the sheet's
 * default container, `surfaceContainerLow`; its content padded 16 dp at each
 * side, 14 dp apart, and below it only the sheet's default system inset: the
 * board's 24 px below is Android's `.safe-bottom`, the system's navigation
 * bar, as the shell's bar reads it; a 32 by 4 dp `.grabber` in
 * `--line-strong` with 18 dp above it and 18 dp below it to the title; the
 * title alone on its row; Cancel, the board's label before a save, in an
 * end-aligned row of its own at the bottom, drawn as the board's Android
 * `.btn-text`: 48 dp tall, 20 dp at the sides, semibold; and behind the sheet
 * the board's `--scrim`, which carries its own alpha.
 *
 * Material's drag handle is the grabber with 22 dp above and below, which
 * TalkBack can press; here it is 48 dp wide too, so the target laid out is
 * 48 dp each way. It keeps that size: the grabber is drawn 4 dp higher in it,
 * and the content moves up 8 dp under the handle's last 8 dp.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun NewTaskSheet(onClose: () -> Unit) {
    ModalBottomSheet(
        onDismissRequest = onClose,
        scrimColor = MaterialTheme.colorScheme.scrim,
        dragHandle = {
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
                .underHandle((HANDLE_PADDING - GRABBER_ABOVE) + (HANDLE_PADDING - GRABBER_BELOW))
                .fillMaxWidth()
                .padding(horizontal = 16.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            Text(
                text = stringResource(DesignR.string.shell_new_task),
                style = MaterialTheme.typography.titleLarge,
                modifier = Modifier.semantics { heading() }
            )
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                TextButton(
                    onClick = onClose,
                    modifier = Modifier.heightIn(min = 48.dp),
                    contentPadding = PaddingValues(horizontal = 20.dp)
                ) {
                    Text(
                        text = stringResource(DesignR.string.capture_cancel),
                        style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold)
                    )
                }
            }
        }
    }
}

/** Lays the content out [overlap] higher, under the handle above it, and that much shorter. */
private fun Modifier.underHandle(overlap: Dp): Modifier = layout { measurable, constraints ->
    val placeable = measurable.measure(constraints)
    val up = overlap.roundToPx()
    layout(placeable.width, placeable.height - up) { placeable.place(0, -up) }
}

/** Material's drag handle: 22 dp above and below its grabber. */
private val HANDLE_PADDING = 22.dp

/** The board's `.sheet` padding (8 dp) and `.grabber` top margin (10 dp). */
private val GRABBER_ABOVE = 18.dp

/** The board's `.grabber` bottom margin (4 dp) and the sheet's gap (14 dp). */
private val GRABBER_BELOW = 18.dp
