package com.stridelikeaboss.core.designsystem

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.staticCompositionLocalOf

/**
 * The app's Material 3 theme in light and dark. Its colour scheme, its type
 * scale and the Stride colours it adds are the ones `mix mobile.tokens`
 * generates from mobile/shared/tokens/tokens.json into DesignTokens.kt, so no
 * colour or size is written here by hand. The scheme is never taken from the
 * device's wallpaper: the app looks the same on every device.
 */
@Composable
public fun StrideTheme(darkTheme: Boolean = isSystemInDarkTheme(), content: @Composable () -> Unit) {
    CompositionLocalProvider(LocalStrideColors provides if (darkTheme) StrideColors.Dark else StrideColors.Light) {
        MaterialTheme(
            colorScheme = if (darkTheme) StrideDarkColorScheme else StrideLightColorScheme,
            typography = StrideTypography,
            content = content
        )
    }
}

/** What [StrideTheme] adds to Material's theme, read as `StrideTheme.colors`. */
public object StrideTheme {
    /**
     * Every Stride colour token in the theme that is showing, for a colour
     * Material's scheme has no role for: a status, a label, a priority.
     */
    public val colors: StrideColors
        @Composable
        @ReadOnlyComposable
        get() = LocalStrideColors.current
}

private val LocalStrideColors = staticCompositionLocalOf { StrideColors.Light }
