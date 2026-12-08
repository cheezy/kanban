package com.stridelikeaboss.core.designsystem

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.text.TextStyle

/**
 * The app's Material 3 theme in light and dark. The colours are Material's
 * defaults and the type scale is Material's set in Geist; both give way to
 * the colours and text styles generated from mobile/shared/tokens/tokens.json
 * when the design system arrives. No colour is written here by hand.
 */
@Composable
fun StrideTheme(darkTheme: Boolean = isSystemInDarkTheme(), content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = if (darkTheme) darkColorScheme() else lightColorScheme(),
        typography = StrideTypography,
        content = content
    )
}

private val StrideTypography: Typography =
    Typography().run {
        fun TextStyle.geist() = copy(fontFamily = StrideFonts.Geist)
        Typography(
            displayLarge = displayLarge.geist(),
            displayMedium = displayMedium.geist(),
            displaySmall = displaySmall.geist(),
            headlineLarge = headlineLarge.geist(),
            headlineMedium = headlineMedium.geist(),
            headlineSmall = headlineSmall.geist(),
            titleLarge = titleLarge.geist(),
            titleMedium = titleMedium.geist(),
            titleSmall = titleSmall.geist(),
            bodyLarge = bodyLarge.geist(),
            bodyMedium = bodyMedium.geist(),
            bodySmall = bodySmall.geist(),
            labelLarge = labelLarge.geist(),
            labelMedium = labelMedium.geist(),
            labelSmall = labelSmall.geist()
        )
    }
