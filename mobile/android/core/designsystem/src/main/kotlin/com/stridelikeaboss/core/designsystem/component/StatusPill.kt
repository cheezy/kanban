package com.stridelikeaboss.core.designsystem.component

import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource

/** A target's status in words on its status colour: On-track, At-risk, Missed or Complete. */
@Composable
public fun StatusPill(status: TargetStatus, modifier: Modifier = Modifier) {
    TonePill(text = stringResource(status.label), tone = status.tone, modifier = modifier)
}
