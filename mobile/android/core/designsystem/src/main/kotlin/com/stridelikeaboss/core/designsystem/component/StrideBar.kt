package com.stridelikeaboss.core.designsystem.component

import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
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
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R
import com.stridelikeaboss.core.designsystem.StrideTheme

/** The design's title in an `.m3-topbar`, titleLarge, 4 dp further in after a back arrow. */
@Composable
public fun StrideBarTitle(text: String, afterBack: Boolean) {
    Text(
        text = text,
        style = MaterialTheme.typography.titleLarge.wrapping(),
        modifier = Modifier
            .padding(start = if (afterBack) TITLE_AFTER_BACK else 0.dp)
            .semantics { heading() }
    )
}

/**
 * Material's icon button is a 40 dp button inside a 48 dp space; this one is
 * 48 dp itself, so the target the person taps is the one laid out. Off, it is
 * `ink-3`, never faded.
 */
@Composable
public fun StrideBackButton(label: String, onClick: () -> Unit, enabled: Boolean = true) {
    IconButton(
        onClick = onClick,
        enabled = enabled,
        colors = IconButtonDefaults.iconButtonColors(disabledContentColor = StrideTheme.colors.ink3),
        modifier = Modifier.size(MIN_TARGET)
    ) {
        Icon(painterResource(R.drawable.ic_back), contentDescription = label)
    }
}

/** An `.m3-topbar` on [container], whose icons are `ink-2`. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
public fun strideBarColors(container: Color): TopAppBarColors = TopAppBarDefaults.topAppBarColors(
    containerColor = container,
    navigationIconContentColor = MaterialTheme.colorScheme.onSurfaceVariant,
    actionIconContentColor = MaterialTheme.colorScheme.onSurfaceVariant
)

private val MIN_TARGET = 48.dp
private val TITLE_AFTER_BACK = 4.dp
