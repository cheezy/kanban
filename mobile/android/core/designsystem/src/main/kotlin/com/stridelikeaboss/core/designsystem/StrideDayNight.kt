package com.stridelikeaboss.core.designsystem

import androidx.compose.material3.ColorScheme

/**
 * The colours of both themes at once, for the home screen widget: a launcher
 * draws it outside [StrideTheme] and picks the theme itself. A screen reads
 * `StrideTheme.colors` and `MaterialTheme.colorScheme` instead.
 */
public object StrideDayNight {
    public val day: StrideColors get() = StrideColors.Light

    public val night: StrideColors get() = StrideColors.Dark

    public val dayScheme: ColorScheme get() = StrideLightColorScheme

    public val nightScheme: ColorScheme get() = StrideDarkColorScheme
}
