package com.stridelikeaboss.core.designsystem.testing

import android.view.View
import androidx.compose.ui.test.junit4.ComposeTestRule
import org.robolectric.util.ReflectionHelpers

/**
 * Takes the focus from the windows on screen before a screenshot: Robolectric
 * gives a sheet's or a dialog's first field a focus a phone does not.
 */
public fun ComposeTestRule.clearSheetFocus() {
    val global = ReflectionHelpers.callStaticMethod<Any>(
        Class.forName("android.view.WindowManagerGlobal"),
        "getInstance"
    )
    val roots = ReflectionHelpers.getField<List<View>>(global, "mViews")
    runOnUiThread {
        for (root in roots) {
            root.findFocus()?.clearFocus()
        }
    }
    waitForIdle()
}
