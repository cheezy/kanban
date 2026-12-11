package com.stridelikeaboss.app

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.SheetTextButton
import com.stridelikeaboss.core.designsystem.component.StrideSheet

/**
 * The New task sheet, a placeholder until the capture task fills it, as the
 * AndroidCapture board draws its `.sheet`: `--surface`, the sheet's default
 * container, `surfaceContainerLow`, with Cancel, the board's label before a
 * save, in an end-aligned row of its own at the bottom.
 */
@Composable
internal fun NewTaskSheet(onClose: () -> Unit) {
    StrideSheet(title = stringResource(DesignR.string.shell_new_task), onDismissRequest = onClose) {
        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
            SheetTextButton(text = stringResource(DesignR.string.capture_cancel), onClick = onClose)
        }
    }
}
