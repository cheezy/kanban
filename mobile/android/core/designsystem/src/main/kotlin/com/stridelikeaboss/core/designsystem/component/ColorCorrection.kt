package com.stridelikeaboss.core.designsystem.component

import android.provider.Settings
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalWindowInfo

/**
 * Whether the system's colour correction is on, as it is for a person who
 * tells some colours apart badly or reads in greyscale. It is read again when
 * the window gets its focus back, as after the person turned it on in Quick
 * Settings.
 */
@Composable
internal fun correctsColors(): Boolean {
    val resolver = LocalContext.current.contentResolver
    val focused = LocalWindowInfo.current.isWindowFocused
    return remember(resolver, focused) { Settings.Secure.getInt(resolver, COLOR_CORRECTION, 0) == 1 }
}

/** The setting's key, which Android lets an app read but gives no constant for. */
internal const val COLOR_CORRECTION: String = "accessibility_display_daltonizer_enabled"
