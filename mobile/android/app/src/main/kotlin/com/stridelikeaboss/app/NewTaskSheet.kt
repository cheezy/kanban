package com.stridelikeaboss.app

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.BottomSheetDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme

/**
 * The New task sheet, a placeholder until the capture task fills it, as the
 * AndroidCapture board draws its `.sheet`: `--surface`, which is the sheet's
 * default container, `surfaceContainerLow`; its content padded 16 dp at each
 * side and 24 dp below, 14 dp apart; a 32 by 4 dp `.grabber` in
 * `--line-strong`; the title alone on its row; and Cancel, the board's label
 * before a save, in an end-aligned row of its own at the bottom, drawn as
 * the board's Android `.btn-text`: 48 dp tall, 20 dp at the sides, semibold.
 *
 * Two departures, where the tokens or TalkBack cannot draw the board:
 * - The grabber keeps Material's 22 dp above and below, not the board's
 *   18 dp, so the handle TalkBack can press keeps its 48 dp touch target.
 * - The scrim is Material's scrim role at its default 32%, because the
 *   tokens carry no `--scrim` (the board's ink at 36% in light, black at
 *   60% in dark); the task that adds that token to the generator draws it.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun NewTaskSheet(onClose: () -> Unit) {
    ModalBottomSheet(
        onDismissRequest = onClose,
        dragHandle = { BottomSheetDefaults.DragHandle(color = StrideTheme.colors.lineStrong) }
    ) {
        Column(
            modifier = Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            Text(
                text = stringResource(DesignR.string.shell_new_task),
                style = MaterialTheme.typography.titleLarge.copy(letterSpacing = TITLE_TRACKING),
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
