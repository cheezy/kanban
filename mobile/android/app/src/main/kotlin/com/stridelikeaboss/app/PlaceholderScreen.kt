package com.stridelikeaboss.app

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.tooling.preview.Preview
import com.stridelikeaboss.core.designsystem.StrideTheme

/** The entry screen until the first feature arrives: the brand name, centred. */
@Composable
fun PlaceholderScreen(modifier: Modifier = Modifier) {
    Surface(modifier = modifier.fillMaxSize()) {
        Box(contentAlignment = Alignment.Center) {
            Text(
                text = stringResource(R.string.app_name),
                style = MaterialTheme.typography.displaySmall,
                modifier = Modifier.semantics { heading() }
            )
        }
    }
}

@Preview(name = "Light")
@Composable
private fun PlaceholderScreenLightPreview() {
    StrideTheme(darkTheme = false) { PlaceholderScreen() }
}

@Preview(name = "Dark")
@Composable
private fun PlaceholderScreenDarkPreview() {
    StrideTheme(darkTheme = true) { PlaceholderScreen() }
}
