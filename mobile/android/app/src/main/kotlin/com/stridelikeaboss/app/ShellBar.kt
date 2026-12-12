package com.stridelikeaboss.app

import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBarColors
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.StrideTextStyles

/** The design's title, titleLarge, 4 dp further in after a back arrow. */
@Composable
internal fun BarTitle(text: String, afterBack: Boolean) {
    Text(
        text = text,
        style = MaterialTheme.typography.titleLarge,
        modifier = Modifier
            .padding(start = if (afterBack) TITLE_AFTER_BACK else 0.dp)
            .semantics { heading() }
    )
}

/** The AndroidDiff board's `.ttl`: the file's name in the mono title style, on one line ending in an ellipsis. */
@Composable
internal fun FileTitle(name: String) {
    Text(
        text = name,
        style = StrideTextStyles.fileTitle,
        // lesson-ok: the board draws the file's name on one line with an ellipsis; the full path wraps below it
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
        modifier = Modifier
            .padding(start = TITLE_AFTER_BACK)
            .semantics { heading() }
    )
}

/**
 * Material's icon button is a 40 dp button inside a 48 dp space; this one is
 * 48 dp itself, as is the avatar's, so the target the person taps is the one
 * laid out.
 */
@Composable
internal fun BackButton(label: String, onClick: () -> Unit) {
    IconButton(onClick = onClick, modifier = Modifier.size(MIN_TARGET)) {
        Icon(painterResource(R.drawable.ic_back), contentDescription = label)
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun barColors(container: Color): TopAppBarColors = TopAppBarDefaults.topAppBarColors(
    containerColor = container,
    navigationIconContentColor = MaterialTheme.colorScheme.onSurfaceVariant,
    actionIconContentColor = MaterialTheme.colorScheme.onSurfaceVariant
)

internal val MIN_TARGET = 48.dp
private val TITLE_AFTER_BACK = 4.dp
