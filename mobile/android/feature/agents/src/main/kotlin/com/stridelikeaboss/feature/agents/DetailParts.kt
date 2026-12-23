package com.stridelikeaboss.feature.agents

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import androidx.annotation.DrawableRes
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.RefreshBox
import com.stridelikeaboss.core.designsystem.component.progressFraction
import com.stridelikeaboss.core.designsystem.component.textScaled
import com.stridelikeaboss.core.designsystem.component.wrapping

/** The board's `.scroll` of the Target and Goal screens: one column at most 640 dp wide, pulled to refresh. */
@Composable
internal fun DetailList(
    refreshing: Boolean,
    onRefresh: () -> Unit,
    tag: String,
    modifier: Modifier = Modifier,
    content: LazyListScope.() -> Unit
) {
    val bottomInset = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    RefreshBox(
        refreshing = refreshing,
        onRefresh = onRefresh,
        modifier = modifier.fillMaxSize(),
        contentAlignment = Alignment.TopCenter
    ) {
        LazyColumn(
            modifier = Modifier.widthIn(max = MAX_WIDTH).fillMaxSize().testTag(tag),
            contentPadding = PaddingValues(
                start = LIST_PADDING,
                top = 6.dp,
                end = LIST_PADDING,
                bottom = 16.dp + bottomInset
            ),
            verticalArrangement = Arrangement.spacedBy(10.dp),
            content = content
        )
    }
}

/** Sunken boxes of [heights] in the shape of what loads, read as one [label]. */
@Composable
internal fun DetailSkeleton(label: String, heights: List<Dp>) {
    Column(
        modifier = Modifier.clearAndSetSemantics { contentDescription = label },
        verticalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        for (height in heights) {
            Box(
                Modifier
                    .fillMaxWidth()
                    .height(height)
                    .background(StrideTheme.colors.surfaceSunken, MaterialTheme.shapes.large)
            )
        }
    }
}

/** The boards' gone state: the [icon], the [sentence] and Show Goals. */
@Composable
internal fun DetailGone(@DrawableRes icon: Int, sentence: String, onShowGoals: () -> Unit) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 40.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(16.dp)
    ) {
        Icon(
            painterResource(icon),
            contentDescription = null,
            tint = StrideTheme.colors.ink3,
            modifier = Modifier.size(textScaled(GONE_ICON))
        )
        Text(
            text = sentence,
            color = StrideTheme.colors.ink2,
            style = StrideTextStyles.body.wrapping(),
            textAlign = TextAlign.Center
        )
        OutlinedButton(
            onClick = onShowGoals,
            shape = CircleShape,
            colors = ButtonDefaults.outlinedButtonColors(
                containerColor = MaterialTheme.colorScheme.surfaceContainerLow,
                contentColor = MaterialTheme.colorScheme.onSurface
            ),
            border = BorderStroke(BUTTON_LINE, MaterialTheme.colorScheme.outline),
            contentPadding = PaddingValues(horizontal = 20.dp + BUTTON_LINE),
            modifier = Modifier.heightIn(min = 48.dp)
        ) {
            Text(
                text = stringResource(DesignR.string.target_show_goals),
                style = MaterialTheme.typography.labelLarge.wrapping(),
                textAlign = TextAlign.Center
            )
        }
    }
}

/** A goal's "4/9" beside its bar, which reads the counts to TalkBack instead. */
@Composable
internal fun FractionText(fraction: AgentsText) {
    Text(
        text = progressFraction(agentsString(fraction), StrideTheme.colors.ink3),
        color = MaterialTheme.colorScheme.onSurface,
        style = StrideTextStyles.targetName.copy(fontFeatureSettings = TABULAR).wrapping(),
        modifier = Modifier.clearAndSetSemantics {}
    )
}

/** The activity this context belongs to, through any wrappers. */
internal tailrec fun Context.activity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.activity()
    else -> null
}

private val MAX_WIDTH = 640.dp
private const val GONE_ICON = 32f
private val BUTTON_LINE = 1.dp
