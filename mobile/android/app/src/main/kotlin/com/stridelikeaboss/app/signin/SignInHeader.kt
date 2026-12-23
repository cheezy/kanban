package com.stridelikeaboss.app.signin

import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.size
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.app.R
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.wrapping

/** The logo, the brand name as the screen's heading, and what the app is for. */
@Composable
internal fun SignInHeader(modifier: Modifier = Modifier) {
    Column(verticalArrangement = Arrangement.spacedBy(16.dp), modifier = modifier) {
        Image(
            painter = painterResource(DesignR.drawable.ic_stride_logo_tile),
            contentDescription = null,
            modifier = Modifier.size(72.dp)
        )
        Text(
            text = stringResource(R.string.app_name),
            // The design's 36 px title in the type scale's largest style, 34 sp.
            style = MaterialTheme.typography.headlineLarge,
            modifier = Modifier.semantics { heading() }
        )
        Text(
            text = stringResource(DesignR.string.sign_in_tagline),
            // The design's 17 sp paragraph: the headline's size at the body's weight and line height.
            style = MaterialTheme.typography.titleMedium.copy(
                fontWeight = FontWeight.Normal,
                lineHeight = MaterialTheme.typography.bodyLarge.lineHeight
            ).wrapping(),
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
    }
}
