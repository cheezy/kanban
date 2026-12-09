package com.stridelikeaboss.core.designsystem

import androidx.compose.material3.ButtonColors
import androidx.compose.material3.ButtonDefaults
import androidx.compose.runtime.Composable

/** The button colours of the design that Material's colour roles do not give. */
public object StrideButtonDefaults {
    /**
     * A screen's main button: ink with surface text, in both themes. Material's
     * own button is the accent, which the design keeps for a text button, the
     * focused field and the selected tab. Disabled, it is the sunken surface
     * with ink 3 text: the design never fades a control with an opacity.
     */
    @Composable
    public fun mainColors(): ButtonColors = ButtonDefaults.buttonColors(
        containerColor = StrideTheme.colors.ink,
        contentColor = StrideTheme.colors.surface,
        disabledContainerColor = StrideTheme.colors.surfaceSunken,
        disabledContentColor = StrideTheme.colors.ink3
    )
}
