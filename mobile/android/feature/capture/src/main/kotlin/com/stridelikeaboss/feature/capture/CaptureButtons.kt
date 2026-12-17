package com.stridelikeaboss.feature.capture

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.LocalMinimumInteractiveComponentSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.dashedBorder
import com.stridelikeaboss.core.designsystem.component.wrapping

/** A disabled button takes no touch, so it keeps no touch area wider than its pill and its dashed edge. */
@Composable
internal fun DisabledLook(enabled: Boolean, content: @Composable () -> Unit) {
    val touchArea = if (enabled) LocalMinimumInteractiveComponentSize.current else Dp.Unspecified
    CompositionLocalProvider(LocalMinimumInteractiveComponentSize provides touchArea, content = content)
}

/** The `.btn`'s height, and when disabled its dashed `line-input` edge, rounded as the pill is. */
@Composable
internal fun Modifier.pill(enabled: Boolean, minHeight: Dp): Modifier {
    val edge = StrideTheme.colors.lineInput
    return heightIn(min = minHeight)
        .then(if (enabled) Modifier else Modifier.dashedBorder(edge, minHeight / 2))
}

/** The load problem's outlined Reload, as the Review screen's. */
@Composable
internal fun ReloadButton(onReload: () -> Unit) {
    OutlinedButton(
        onClick = onReload,
        shape = CircleShape,
        colors = ButtonDefaults.outlinedButtonColors(
            containerColor = MaterialTheme.colorScheme.surfaceContainerLow,
            contentColor = MaterialTheme.colorScheme.onSurface
        ),
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline),
        contentPadding = PaddingValues(horizontal = 14.dp),
        modifier = Modifier.heightIn(min = RELOAD_HEIGHT).testTag(CaptureTags.RELOAD)
    ) {
        Text(
            text = stringResource(DesignR.string.review_reload),
            style = MaterialTheme.typography.labelLarge.wrapping()
        )
    }
}

private val RELOAD_HEIGHT = 36.dp
