package com.stridelikeaboss.core.designsystem

import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight

/**
 * The Geist and Geist Mono variable fonts, the same files the iOS app bundles
 * (test/kanban/mobile/font_parity_test.exs keeps them identical). Their
 * licence ships in the APK at assets/licenses/Geist-OFL.txt.
 */
public object StrideFonts {
    public val Geist: FontFamily =
        FontFamily(
            geist(R.font.geist_variable, FontWeight.Normal),
            geist(R.font.geist_variable, FontWeight.Medium),
            geist(R.font.geist_variable, FontWeight.SemiBold),
            geist(R.font.geist_variable, FontWeight.Bold)
        )

    public val GeistMono: FontFamily =
        FontFamily(
            geist(R.font.geist_mono_variable, FontWeight.Normal),
            geist(R.font.geist_mono_variable, FontWeight.Medium),
            geist(R.font.geist_mono_variable, FontWeight.SemiBold),
            geist(R.font.geist_mono_variable, FontWeight.Bold)
        )

    private fun geist(resource: Int, weight: FontWeight): Font = Font(
        resId = resource,
        weight = weight,
        variationSettings = FontVariation.Settings(FontVariation.weight(weight.weight))
    )
}
