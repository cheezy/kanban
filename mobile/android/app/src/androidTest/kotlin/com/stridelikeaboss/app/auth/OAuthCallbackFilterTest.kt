package com.stridelikeaboss.app.auth

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ResolveInfo
import android.net.Uri
import android.os.Build
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Asks the installed debug app's package manager which of its activities a
 * link opens: the callback path, on the Stride host, reaches the callback
 * activity, and nothing else on that host does. Names stay without spaces,
 * which D8 rejects below API 30.
 */
@RunWith(AndroidJUnit4::class)
class OAuthCallbackFilterTest {
    private val context = ApplicationProvider.getApplicationContext<Context>()

    private fun handlers(link: String): List<String> = OAuthCallbackHandlers.of(context, link)

    @Test
    fun theHttpsCallbackOpensTheCallbackActivity() {
        assertEquals(
            listOf(CALLBACK_ACTIVITY),
            handlers("https://www.stridelikeaboss.com/oauth/callback?code=a&state=b")
        )
    }

    @Test
    fun theDebugBuildAlsoOpensTheSchemeCallback() {
        assertEquals(listOf(CALLBACK_ACTIVITY), handlers("com.stridelikeaboss.app:/oauth/callback?code=a&state=b"))
    }

    private companion object {
        const val CALLBACK_ACTIVITY = "com.stridelikeaboss.app.auth.OAuthCallbackActivity"
    }
}

/** Which of the installed app's activities a browsable link opens. */
internal object OAuthCallbackHandlers {
    fun of(context: Context, link: String): List<String> {
        val intent =
            Intent(Intent.ACTION_VIEW, Uri.parse(link))
                .addCategory(Intent.CATEGORY_BROWSABLE)
                .setPackage(context.packageName)
        val found: List<ResolveInfo> =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                context.packageManager.queryIntentActivities(intent, PackageManager.ResolveInfoFlags.of(0))
            } else {
                @Suppress("DEPRECATION")
                context.packageManager.queryIntentActivities(intent, 0)
            }
        return found.map { it.activityInfo.name }
    }
}
