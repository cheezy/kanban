package com.stridelikeaboss.app.auth

import android.content.Context
import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import com.stridelikeaboss.app.MainActivity
import com.stridelikeaboss.core.auth.CallbackRoute
import com.stridelikeaboss.core.auth.SignInCallbacks
import dagger.hilt.android.AndroidEntryPoint
import javax.inject.Inject

/**
 * Receives the OAuth callback: the verified App Link
 * `https://www.stridelikeaboss.com/oauth/callback`, and in a debug build the
 * private-use scheme too. It has no screen: it hands the callback to the
 * waiting sign-in, or opens it on the web with `web=1` when none waits, and
 * finishes. It never logs the callback, which carries the code and state.
 */
@AndroidEntryPoint
internal class OAuthCallbackActivity : ComponentActivity() {
    @Inject
    lateinit var callbacks: SignInCallbacks

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        route(intent?.dataString)
        finish()
    }

    private fun route(callback: String?) {
        val route = callback?.let(callbacks::receive) ?: CallbackRoute.OpenApp
        startActivity(CallbackNavigation.next(this, route))
    }
}

/** Where the app goes after a callback. */
internal object CallbackNavigation {
    /**
     * The page in a named browser for [CallbackRoute.OpenOnWeb], and the app
     * for every other route, and when no browser is installed: a callback
     * never leaves the person with nothing on screen.
     */
    fun next(context: Context, route: CallbackRoute): Intent =
        (route as? CallbackRoute.OpenOnWeb)?.let { WebFallback.intent(context, it.url) } ?: app(context)

    private fun app(context: Context): Intent = Intent(context, MainActivity::class.java)
        .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
}
