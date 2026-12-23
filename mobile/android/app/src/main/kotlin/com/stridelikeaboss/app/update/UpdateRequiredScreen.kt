package com.stridelikeaboss.app.update

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.app.R
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideButtonDefaults
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.wrapping

/**
 * Takes the place of the whole app once the server refuses this version of it,
 * as the iOS app's UpdateRequiredView does. The text scrolls when it outgrows
 * the screen at large font scales, so the button is always reachable.
 */
@Composable
internal fun UpdateRequiredScreen(onOpenStore: () -> Unit, modifier: Modifier = Modifier) {
    Surface(modifier = modifier.fillMaxSize()) {
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .safeDrawingPadding()
                .padding(24.dp)
        ) {
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(16.dp),
                modifier = Modifier.widthIn(max = updateRequiredWidth(LocalDensity.current.fontScale))
            ) {
                Icon(
                    painter = painterResource(R.drawable.ic_update_required),
                    contentDescription = null,
                    modifier = Modifier.size(48.dp)
                )
                Text(
                    text = stringResource(DesignR.string.update_required_title),
                    style = MaterialTheme.typography.headlineSmall.wrapping(),
                    textAlign = TextAlign.Center,
                    modifier = Modifier.semantics { heading() }
                )
                Text(
                    text = stringResource(DesignR.string.update_required_message),
                    style = MaterialTheme.typography.bodyLarge.wrapping(),
                    textAlign = TextAlign.Center
                )
                Button(
                    onClick = onOpenStore,
                    colors = StrideButtonDefaults.mainColors(),
                    modifier = Modifier
                        .padding(top = 8.dp)
                        .fillMaxWidth()
                ) {
                    Text(
                        text = stringResource(DesignR.string.update_required_action_play),
                        style = LocalTextStyle.current.wrapping(),
                        textAlign = TextAlign.Center
                    )
                }
            }
        }
    }
}

/**
 * How wide the text may run: as on iOS, wider at large font scales, where a
 * line holds only a word or two.
 */
internal fun updateRequiredWidth(fontScale: Float): Dp = if (fontScale >= LARGE_FONT_SCALE) 640.dp else 400.dp

private const val LARGE_FONT_SCALE = 1.5f

@Preview(name = "Light")
@Composable
private fun UpdateRequiredLightPreview() {
    StrideTheme(darkTheme = false) { UpdateRequiredScreen(onOpenStore = {}) }
}

@Preview(name = "Dark")
@Composable
private fun UpdateRequiredDarkPreview() {
    StrideTheme(darkTheme = true) { UpdateRequiredScreen(onOpenStore = {}) }
}

@Preview(name = "Largest text", fontScale = 2f, locale = "de")
@Composable
private fun UpdateRequiredLargestTextPreview() {
    StrideTheme { UpdateRequiredScreen(onOpenStore = {}) }
}
