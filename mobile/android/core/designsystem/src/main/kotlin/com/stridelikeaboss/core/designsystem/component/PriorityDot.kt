package com.stridelikeaboss.core.designsystem.component

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import com.stridelikeaboss.core.designsystem.StrideTheme

/** A small dot in the priority's colour, which TalkBack reads in words ("Critical priority"). */
@Composable
public fun PriorityDot(priority: Priority, modifier: Modifier = Modifier) {
    val reading = stringResource(priority.label)
    Box(
        modifier
            .size(textScaled(DOT))
            .background(priority.color(StrideTheme.colors), CircleShape)
            .clearAndSetSemantics { contentDescription = reading }
    )
}

private const val DOT = 7f
