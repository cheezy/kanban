package com.stridelikeaboss.app.update

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri

/**
 * Opens the store page in whatever app handles it: Google Play when it is
 * installed, a browser otherwise. Returns false when nothing can open it, so
 * the screen stays as it is rather than crashing.
 */
internal fun Context.openStore(link: String): Boolean = try {
    startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(link)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    true
} catch (_: ActivityNotFoundException) {
    false
}
