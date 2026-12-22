package com.stridelikeaboss.feature.agents

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.adaptive.WindowAdaptiveInfo
import androidx.compose.material3.adaptive.currentWindowAdaptiveInfoV2
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.ListDetailPane
import com.stridelikeaboss.core.designsystem.component.wrapping

/**
 * The Agents destination beside the navigation rail: its board as the [list],
 * and the [detail] of the target or goal picked there, or a sentence asking
 * for a pick while there is none. A task opened from the detail is the [extra]
 * pane, which takes the detail's place while the list stays.
 */
@Composable
public fun StatusListDetailPane(
    list: @Composable () -> Unit,
    detail: (@Composable () -> Unit)?,
    extra: (@Composable () -> Unit)?,
    modifier: Modifier = Modifier
): Unit = StatusListDetailPane(currentWindowAdaptiveInfoV2(), list, detail, extra, modifier)

/** The panes in the window [adaptiveInfo] describes: at a half-open or separating hinge each keeps to its side. */
@Composable
internal fun StatusListDetailPane(
    adaptiveInfo: WindowAdaptiveInfo,
    list: @Composable () -> Unit,
    detail: (@Composable () -> Unit)?,
    extra: (@Composable () -> Unit)?,
    modifier: Modifier = Modifier
) {
    ListDetailPane(
        list = list,
        detail = { if (detail == null) NothingPicked() else detail() },
        modifier = modifier,
        extra = extra,
        adaptiveInfo = adaptiveInfo
    )
}

/** The detail before a target or goal is picked, centred as beside Review's queue. */
@Composable
private fun NothingPicked() {
    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(MaterialTheme.colorScheme.background)
            .navigationBarsPadding()
            .padding(24.dp)
            .testTag(StatusPaneTags.NOTHING_PICKED),
        contentAlignment = Alignment.Center
    ) {
        Text(
            text = stringResource(DesignR.string.agents_detail_empty),
            color = StrideTheme.colors.ink2,
            style = MaterialTheme.typography.bodyLarge.wrapping(),
            textAlign = TextAlign.Center
        )
    }
}

/** The tags the panes' tests find their parts by. */
internal object StatusPaneTags {
    const val NOTHING_PICKED = "status-nothing-picked"
}
