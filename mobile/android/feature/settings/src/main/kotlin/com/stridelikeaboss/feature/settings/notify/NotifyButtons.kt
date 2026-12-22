package com.stridelikeaboss.feature.settings.notify

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideButtonDefaults
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.StatusTone
import com.stridelikeaboss.core.designsystem.component.StrideNotice
import com.stridelikeaboss.core.designsystem.component.dashedBorder
import com.stridelikeaboss.core.designsystem.component.wrapping

/** The prompt's two answers, under why the last Turn on failed. */
@Composable
internal fun NotifyButtons(state: NotifyPromptUiState, actions: NotifyPromptActions, modifier: Modifier = Modifier) {
    Column(
        verticalArrangement = Arrangement.spacedBy(4.dp),
        modifier = modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 12.dp)
    ) {
        if (state.saveFailed) {
            StrideNotice(
                text = stringResource(DesignR.string.notify_save_failed),
                icon = DesignR.drawable.ic_warning,
                tone = StatusTone.Blocked,
                onClose = actions.closeNotice,
                modifier = Modifier.padding(bottom = 8.dp).testTag(NotifyTags.NOTICE)
            )
        }
        TurnOnButton(enabled = state.canAnswer, onTurnOn = actions.turnOn)
        TextButton(
            onClick = actions.notNow,
            enabled = state.canAnswer,
            shape = CircleShape,
            colors = ButtonDefaults.textButtonColors(
                contentColor = MaterialTheme.colorScheme.primary,
                disabledContentColor = StrideTheme.colors.ink3
            ),
            contentPadding = BUTTON_PADDING,
            modifier = Modifier.fillMaxWidth().heightIn(min = 44.dp).testTag(NotifyTags.NOT_NOW)
        ) {
            Text(
                text = stringResource(DesignR.string.notify_not_now),
                style = StrideTextStyles.buttonText.wrapping(),
                textAlign = TextAlign.Center
            )
        }
    }
}

/** The board's `.btn-primary`; disabled, it has the design's dashed `.btn[disabled]` edge. */
@Composable
private fun TurnOnButton(enabled: Boolean, onTurnOn: () -> Unit) {
    val edge = if (enabled) Modifier else Modifier.dashedBorder(StrideTheme.colors.lineInput, MAIN_HEIGHT / 2)
    Button(
        onClick = onTurnOn,
        enabled = enabled,
        shape = CircleShape,
        colors = StrideButtonDefaults.mainColors(),
        contentPadding = BUTTON_PADDING,
        modifier = Modifier.fillMaxWidth().heightIn(min = MAIN_HEIGHT).then(edge).testTag(NotifyTags.TURN_ON)
    ) {
        Text(
            text = stringResource(DesignR.string.notify_turn_on),
            style = MaterialTheme.typography.titleMedium.wrapping(),
            textAlign = TextAlign.Center
        )
    }
}

private val MAIN_HEIGHT = 52.dp

/** `.btn`'s sides; the text grows the button up and down at large font scales. */
private val BUTTON_PADDING = PaddingValues(horizontal = 20.dp, vertical = 8.dp)
