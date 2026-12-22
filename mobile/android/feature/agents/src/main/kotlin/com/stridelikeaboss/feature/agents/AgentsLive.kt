package com.stridelikeaboss.feature.agents

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.textScaled
import com.stridelikeaboss.core.designsystem.component.wrapping

/** The board's `.live` marker in the top bar while the roster shown is the server's latest. */
@Composable
public fun AgentsLiveMarker(viewModel: AgentsViewModel, modifier: Modifier = Modifier) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    if (state.isLive) LiveMarker(modifier)
}

/** A 7 dp `st-done` dot and Live in `st-done`, read once by TalkBack. */
@Composable
internal fun LiveMarker(modifier: Modifier = Modifier) {
    val done = StrideTheme.colors.stDone
    Row(
        modifier = modifier
            .padding(end = 16.dp)
            .semantics(mergeDescendants = true) {}
            .testTag(AgentsTags.LIVE),
        horizontalArrangement = Arrangement.spacedBy(5.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Box(Modifier.size(textScaled(DOT)).background(done, CircleShape))
        Text(stringResource(DesignR.string.agents_live), color = done, style = StrideTextStyles.live.wrapping())
    }
}

private const val DOT = 7f
