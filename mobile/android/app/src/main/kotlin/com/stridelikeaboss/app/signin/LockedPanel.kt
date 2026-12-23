package com.stridelikeaboss.app.signin

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideButtonDefaults
import com.stridelikeaboss.core.designsystem.component.wrapping

/**
 * Takes the Sign in button's place when the person is signed in but their
 * plan does not include the app. The app asks again each time it comes back.
 */
@Composable
internal fun LockedPanel(onSeePlans: () -> Unit, modifier: Modifier = Modifier) {
    Card(
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceContainerLow),
        shape = MaterialTheme.shapes.large,
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
        modifier = modifier
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp), modifier = Modifier.padding(16.dp)) {
            Text(
                text = stringResource(DesignR.string.sign_in_locked_title),
                style = MaterialTheme.typography.titleMedium.wrapping(),
                modifier = Modifier.semantics { heading() }
            )
            Text(
                text = stringResource(DesignR.string.sign_in_locked_message),
                style = MaterialTheme.typography.bodyLarge.wrapping()
            )
            Button(
                onClick = onSeePlans,
                colors = StrideButtonDefaults.mainColors(),
                modifier = Modifier
                    .padding(top = 4.dp)
                    .fillMaxWidth()
                    .heightIn(min = 52.dp)
            ) {
                Text(
                    text = stringResource(DesignR.string.sign_in_locked_action),
                    style = MaterialTheme.typography.titleMedium.wrapping(),
                    textAlign = TextAlign.Center
                )
            }
        }
    }
}
