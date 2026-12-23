package com.stridelikeaboss.core.designsystem.component

import androidx.compose.foundation.layout.BoxScope
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import com.stridelikeaboss.core.designsystem.R

/**
 * A list pulled down to refresh, which TalkBack refreshes with the Reload
 * action, so it needs no swipe. While [enabled] is false it takes neither.
 */
@Composable
public fun RefreshBox(
    refreshing: Boolean,
    onRefresh: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    contentAlignment: Alignment = Alignment.TopStart,
    content: @Composable BoxScope.() -> Unit
) {
    val reload = CustomAccessibilityAction(stringResource(R.string.review_reload)) {
        onRefresh()
        true
    }
    PullToRefreshBox(
        isRefreshing = refreshing,
        onRefresh = onRefresh,
        modifier = modifier.semantics { if (enabled) customActions = listOf(reload) },
        enabled = enabled,
        contentAlignment = contentAlignment,
        content = content
    )
}
