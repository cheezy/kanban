package com.stridelikeaboss.core.designsystem.component

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.VerticalDivider
import androidx.compose.material3.adaptive.ExperimentalMaterial3AdaptiveApi
import androidx.compose.material3.adaptive.WindowAdaptiveInfo
import androidx.compose.material3.adaptive.currentWindowAdaptiveInfoV2
import androidx.compose.material3.adaptive.layout.AnimatedPane
import androidx.compose.material3.adaptive.layout.ListDetailPaneScaffold
import androidx.compose.material3.adaptive.layout.PaneAdaptedValue
import androidx.compose.material3.adaptive.layout.ThreePaneScaffoldValue
import androidx.compose.material3.adaptive.layout.calculatePaneScaffoldDirective
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.min

/**
 * A destination's [list] beside its [detail]: the list is 300 dp wide, or
 * half a narrow window, and at a half-open or separating hinge each pane
 * keeps to its side. The [extra] pane takes the detail's place while there is
 * one. [adaptiveInfo] describes the window.
 */
@OptIn(ExperimentalMaterial3AdaptiveApi::class)
@Composable
public fun ListDetailPane(
    list: @Composable () -> Unit,
    detail: @Composable () -> Unit,
    modifier: Modifier = Modifier,
    extra: (@Composable () -> Unit)? = null,
    adaptiveInfo: WindowAdaptiveInfo = currentWindowAdaptiveInfoV2()
) {
    val directive = calculatePaneScaffoldDirective(adaptiveInfo).copy(horizontalPartitionSpacerSize = 0.dp)
    BoxWithConstraints(modifier.fillMaxSize()) {
        val listWidth = min(LIST_COLUMN + LINE, maxWidth / 2)
        ListDetailPaneScaffold(
            directive = directive,
            value = ThreePaneScaffoldValue(
                primary = shownWhen(extra == null),
                secondary = PaneAdaptedValue.Expanded,
                tertiary = shownWhen(extra != null)
            ),
            listPane = {
                AnimatedPane(Modifier.preferredWidth(listWidth)) {
                    Row(Modifier.fillMaxSize()) {
                        Box(Modifier.weight(1f)) { list() }
                        VerticalDivider(thickness = LINE, color = MaterialTheme.colorScheme.outlineVariant)
                    }
                }
            },
            detailPane = { AnimatedPane(Modifier.preferredWidth(maxWidth - listWidth)) { detail() } },
            extraPane = { AnimatedPane(Modifier.preferredWidth(maxWidth - listWidth)) { extra?.invoke() } }
        )
    }
}

@OptIn(ExperimentalMaterial3AdaptiveApi::class)
private fun shownWhen(shows: Boolean): PaneAdaptedValue =
    if (shows) PaneAdaptedValue.Expanded else PaneAdaptedValue.Hidden

private val LIST_COLUMN = 300.dp
private val LINE = 1.dp
