package com.stridelikeaboss.feature.settings.notify

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.data.NotifyMode
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.wrapping

/** What the prompt's controls do. */
@Immutable
internal class NotifyPromptActions(
    val choose: (NotifyMode) -> Unit,
    val setQuietHours: (Boolean) -> Unit,
    val turnOn: () -> Unit,
    val notNow: () -> Unit,
    val closeNotice: () -> Unit
)

/**
 * Turn on notifications, as the design's AndroidNotify draws it: what a
 * notification looks like, which events send one, and the quiet hours, over
 * its two answers, which stay in view until the text is large.
 */
@Composable
internal fun NotifyPromptScreen(
    state: NotifyPromptUiState,
    actions: NotifyPromptActions,
    modifier: Modifier = Modifier
) {
    val pinned = NotifyPromptLayout.pinsButtons(LocalDensity.current.fontScale)
    Surface(modifier = modifier.fillMaxSize()) {
        Box(contentAlignment = Alignment.TopCenter, modifier = Modifier.fillMaxSize().safeDrawingPadding()) {
            Column(Modifier.widthIn(max = NotifyPromptLayout.MaxWidth).fillMaxSize()) {
                Column(Modifier.weight(1f).verticalScroll(rememberScrollState())) {
                    NotifyBody(state, actions)
                    if (!pinned) NotifyButtons(state, actions)
                }
                if (pinned) NotifyButtons(state, actions)
            }
        }
    }
}

@Composable
private fun NotifyBody(state: NotifyPromptUiState, actions: NotifyPromptActions) {
    Column(
        verticalArrangement = Arrangement.spacedBy(22.dp),
        modifier = Modifier.fillMaxWidth().padding(top = 12.dp)
    ) {
        NotifySamples(NotifySample.board, Modifier.padding(horizontal = 20.dp))
        Column(
            verticalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier.padding(horizontal = 20.dp)
        ) {
            Text(
                text = stringResource(DesignR.string.notify_title),
                style = MaterialTheme.typography.headlineMedium.wrapping(),
                modifier = Modifier.semantics { heading() }
            )
            Text(
                text = stringResource(DesignR.string.notify_promise),
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                style = MaterialTheme.typography.bodyLarge.wrapping()
            )
        }
        // The Android `.group` runs 16 dp past the body's sides, so its rows line up with the text.
        NotifyChoices(state, actions, Modifier.padding(horizontal = 4.dp))
    }
}

private val previewActions = NotifyPromptActions({}, {}, {}, {}, {})
private val previewState = NotifyPromptUiState(deviceZone = "Europe/London")

@Preview(name = "Light")
@Composable
private fun NotifyLightPreview() {
    StrideTheme(darkTheme = false) { NotifyPromptScreen(previewState, previewActions) }
}

@Preview(name = "Dark")
@Composable
private fun NotifyDarkPreview() {
    StrideTheme(darkTheme = true) { NotifyPromptScreen(previewState, previewActions) }
}

@Preview(name = "Largest text", fontScale = 2f, locale = "de")
@Composable
private fun NotifyLargestTextPreview() {
    StrideTheme { NotifyPromptScreen(previewState.copy(saveFailed = true), previewActions) }
}
