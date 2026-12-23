package com.stridelikeaboss.feature.settings.notify

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.textScaled
import com.stridelikeaboss.core.designsystem.component.wrapping

/** The example notifications, a picture to TalkBack: read one by one they would pass for real ones. */
@Composable
internal fun NotifySamples(samples: List<NotifySample>, modifier: Modifier = Modifier) {
    val label = stringResource(DesignR.string.notify_samples_label)
    Column(
        verticalArrangement = Arrangement.spacedBy(8.dp),
        modifier = modifier
            .fillMaxWidth()
            .clearAndSetSemantics {
                contentDescription = label
                role = Role.Image
                testTag = NotifyTags.SAMPLES
            }
            .background(StrideTheme.colors.surfaceSunken, RoundedCornerShape(24.dp))
            .padding(horizontal = 14.dp, vertical = 18.dp)
    ) {
        // Each card after the first is inset 8 dp more on both sides, as a stack recedes.
        samples.forEachIndexed { index, sample -> SampleCard(sample, Modifier.padding(horizontal = 8.dp * index)) }
    }
}

/** The board's `.os-card`: the notification's look on both platforms, with its logo, title and what it holds up. */
@Composable
private fun SampleCard(sample: NotifySample, modifier: Modifier = Modifier) {
    val icon = textScaled(ICON)
    Surface(
        shape = RoundedCornerShape(20.dp),
        color = MaterialTheme.colorScheme.surfaceContainerLow,
        border = BorderStroke(BORDER, MaterialTheme.colorScheme.outlineVariant),
        shadowElevation = 1.dp,
        modifier = modifier.fillMaxWidth()
    ) {
        Column(
            verticalArrangement = Arrangement.spacedBy(4.dp),
            modifier = Modifier.padding(horizontal = 14.dp + BORDER, vertical = 12.dp + BORDER)
        ) {
            Row(
                horizontalArrangement = Arrangement.spacedBy(ICON_GAP),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Image(
                    painter = painterResource(DesignR.drawable.ic_stride_logo_tile),
                    contentDescription = null,
                    modifier = Modifier.size(icon)
                )
                Text(
                    text = stringResource(sample.title, sample.identifier),
                    color = MaterialTheme.colorScheme.onSurface,
                    style = StrideTextStyles.noticeTitle.wrapping(),
                    modifier = Modifier.weight(1f)
                )
                if (sample.justNow) {
                    Text(
                        text = stringResource(DesignR.string.notify_sample_now),
                        color = StrideTheme.colors.ink3,
                        style = StrideTextStyles.rowNote.wrapping()
                    )
                }
            }
            sample.holdsUp?.let { count ->
                Text(
                    text = pluralStringResource(DesignR.plurals.notify_sample_holds_up, count, count),
                    color = StrideTheme.colors.ink2,
                    style = StrideTextStyles.footnote.wrapping(),
                    modifier = Modifier.padding(start = icon + ICON_GAP)
                )
            }
        }
    }
}

private const val ICON = 22f
private val ICON_GAP = 8.dp
private val BORDER = 1.dp
