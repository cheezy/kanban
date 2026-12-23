package com.stridelikeaboss.core.designsystem.testing

import android.content.res.Configuration
import android.os.Build
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFontFamilyResolver
import androidx.compose.ui.text.font.createFontFamilyResolver

/** Draws [content] as Android does with Bold text on, which Robolectric has no qualifier for. */
@Composable
public fun BoldText(content: @Composable () -> Unit) {
    val context = LocalContext.current
    val current = LocalConfiguration.current
    val resolver = remember(context, current) {
        val configuration = Configuration(current)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) configuration.fontWeightAdjustment = BOLD_TEXT
        createFontFamilyResolver(context.createConfigurationContext(configuration))
    }
    CompositionLocalProvider(LocalFontFamilyResolver provides resolver, content = content)
}

/** What Android's Bold text setting adds to each font's weight. */
private const val BOLD_TEXT = 300
