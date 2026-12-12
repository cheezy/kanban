package com.stridelikeaboss.feature.review

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.view.Window
import android.view.WindowManager
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.ui.platform.LocalContext
import java.util.WeakHashMap

/**
 * Keeps the window out of screenshots, screen recordings and the recent apps
 * preview while a review or one of its files is in the composition (design
 * §9.3). The flag stays while any holder remains, so a file pushed over its
 * review keeps it through the change, and it goes when the last one leaves,
 * unless the window was secure before the first came.
 */
@Composable
internal fun SecureWindow() {
    val window = LocalContext.current.activity()?.window
    DisposableEffect(window) {
        window?.let(SecureHolds::take)
        onDispose { window?.let(SecureHolds::release) }
    }
}

/** The holders of each window's flag; touched only on the main thread, as compositions are. */
internal object SecureHolds {
    private class Hold(var count: Int, val wasSecure: Boolean)

    private val holds = WeakHashMap<Window, Hold>()

    fun take(window: Window) {
        val hold = holds.getOrPut(window) { Hold(0, window.isSecure()) }
        hold.count += 1
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }

    fun release(window: Window) {
        val hold = holds[window] ?: return
        hold.count -= 1
        if (hold.count > 0) return
        holds.remove(window)
        if (!hold.wasSecure) window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }

    private fun Window.isSecure(): Boolean = attributes.flags and WindowManager.LayoutParams.FLAG_SECURE != 0
}

/** The activity this context belongs to, through any wrappers. */
internal tailrec fun Context.activity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.activity()
    else -> null
}
