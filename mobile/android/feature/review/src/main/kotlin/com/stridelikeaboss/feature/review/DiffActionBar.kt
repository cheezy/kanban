package com.stridelikeaboss.feature.review

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideButtonDefaults
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.textScaled
import com.stridelikeaboss.core.designsystem.component.wrapping

/**
 * The pinned `.actionbar` under the file: Back to verdicts, Previous and
 * Next file side by side, stacked across the width when the bar is narrow or
 * the text is at its largest, where Previous says its name in words.
 */
@Composable
internal fun DiffActionBar(state: DiffUiState, actions: DiffActions) {
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .background(StrideTheme.colors.surface2)
            .windowInsetsPadding(WindowInsets.navigationBars),
        contentAlignment = Alignment.Center
    ) {
        BoxWithConstraints(
            modifier = Modifier
                .widthIn(max = MAX_WIDTH)
                .fillMaxWidth()
                .padding(start = BAR_SIDE, top = 12.dp, end = BAR_SIDE, bottom = 32.dp)
                .testTag(DiffTags.ACTION_BAR)
        ) {
            val layout = DiffBarLayout.of(maxWidth.value + 2 * BAR_SIDE.value, LocalDensity.current.fontScale)
            when (layout) {
                DiffBarLayout.SIDE_BY_SIDE -> Row(horizontalArrangement = Arrangement.spacedBy(BAR_GAP)) {
                    BackButton(actions, Modifier)
                    PreviousButton(state, actions, inWords = false, Modifier.size(BAR_HEIGHT))
                    NextButton(state, actions, Modifier.weight(1f))
                }

                DiffBarLayout.STACKED -> Column(verticalArrangement = Arrangement.spacedBy(BAR_GAP)) {
                    BackButton(actions, Modifier.fillMaxWidth())
                    PreviousButton(state, actions, inWords = true, Modifier.fillMaxWidth())
                    NextButton(state, actions, Modifier.fillMaxWidth())
                }
            }
        }
    }
}

@Composable
private fun BackButton(actions: DiffActions, modifier: Modifier) {
    OutlinedButton(
        onClick = actions.onBack,
        shape = CircleShape,
        colors = outlinedColors(),
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline),
        contentPadding = BUTTON_PADDING,
        modifier = modifier.pill(enabled = true, minHeight = BAR_HEIGHT).testTag(DiffTags.BACK)
    ) {
        Label(stringResource(DesignR.string.diff_back_to_verdicts))
    }
}

/** Previous file: an arrow named for TalkBack in the row, its name in words when stacked. */
@Composable
private fun PreviousButton(state: DiffUiState, actions: DiffActions, inWords: Boolean, modifier: Modifier) {
    val enabled = state.canPage
    val name = stringResource(DesignR.string.diff_previous_file)
    DisabledLook(enabled) {
        OutlinedButton(
            onClick = actions.onPrevious,
            enabled = enabled,
            shape = CircleShape,
            colors = outlinedColors(),
            border = if (enabled) BorderStroke(1.dp, MaterialTheme.colorScheme.outline) else null,
            contentPadding = if (inWords) STACKED_PREVIOUS_PADDING else PaddingValues(0.dp),
            modifier = modifier.pill(enabled, BAR_HEIGHT).testTag(DiffTags.PREVIOUS)
        ) {
            Icon(
                painterResource(R.drawable.ic_review_chevron_start),
                contentDescription = if (inWords) null else name,
                modifier = Modifier.size(textScaled(CHEVRON))
            )
            if (inWords) {
                Spacer(Modifier.size(6.dp))
                Label(name)
            }
        }
    }
}

@Composable
private fun NextButton(state: DiffUiState, actions: DiffActions, modifier: Modifier) {
    val enabled = state.canPage
    DisabledLook(enabled) {
        Button(
            onClick = actions.onNext,
            enabled = enabled,
            shape = CircleShape,
            colors = StrideButtonDefaults.mainColors(),
            contentPadding = BUTTON_PADDING,
            modifier = modifier.pill(enabled, BAR_HEIGHT).testTag(DiffTags.NEXT)
        ) {
            Label(stringResource(DesignR.string.diff_next_file))
            Spacer(Modifier.size(6.dp))
            Icon(
                painterResource(R.drawable.ic_review_chevron_end),
                contentDescription = null,
                modifier = Modifier.size(textScaled(CHEVRON))
            )
        }
    }
}

@Composable
private fun RowScope.Label(text: String) {
    Text(text = text, style = MaterialTheme.typography.labelLarge.wrapping(), textAlign = TextAlign.Center)
}

private val BAR_HEIGHT = 48.dp
private val BAR_GAP = 8.dp
private val BAR_SIDE = 16.dp
private val BUTTON_PADDING = PaddingValues(horizontal = 20.dp)
private val STACKED_PREVIOUS_PADDING = PaddingValues(horizontal = 14.dp)
private const val CHEVRON = 20f
