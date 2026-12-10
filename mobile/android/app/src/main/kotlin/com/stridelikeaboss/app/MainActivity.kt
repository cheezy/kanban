package com.stridelikeaboss.app

import android.content.ActivityNotFoundException
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.runtime.getValue
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import com.stridelikeaboss.app.auth.WebFallback
import com.stridelikeaboss.app.signin.SignInEffect
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.app.update.openStore
import com.stridelikeaboss.core.designsystem.StrideTheme
import dagger.hilt.android.AndroidEntryPoint
import kotlinx.coroutines.launch

/**
 * The app's single activity. It shows the Sign in screen until the device is
 * signed in and its plan includes the app, then the placeholder until the
 * first screens arrive, and the Update required screen once the server
 * refuses this version. It opens the browser for the sign-in view model and
 * tells it when the app comes to the front and leaves it.
 */
@AndroidEntryPoint
internal class MainActivity : ComponentActivity() {
    private val app: AppViewModel by viewModels()
    private val signIn: SignInViewModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent {
            val state by app.uiState.collectAsStateWithLifecycle()
            val signInState by signIn.uiState.collectAsStateWithLifecycle()
            StrideTheme {
                StrideApp(
                    state = state,
                    signIn = signInState,
                    signInActions = signIn,
                    onOpenStore = { link -> openStore(link) }
                )
            }
        }
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) { signIn.effects.collect { effect -> run(effect) } }
        }
    }

    override fun onStart() {
        super.onStart()
        signIn.onForeground()
    }

    override fun onStop() {
        // A stop for a new configuration, as when its window is resized beside
        // the browser, is not the app leaving the front.
        if (!isChangingConfigurations) signIn.onBackground()
        super.onStop()
    }

    private fun run(effect: SignInEffect) {
        when (effect) {
            is SignInEffect.OpenAuthorizePage -> signIn.onAuthorizePage(signIn.browser.open(this, effect.url))
            is SignInEffect.OpenWebPage -> openWebPage(effect.url)
        }
    }

    /** In a named browser; with none installed the screen stays as it is. */
    private fun openWebPage(url: String) {
        val intent = WebFallback.intent(this, url) ?: return
        try {
            startActivity(intent)
        } catch (_: ActivityNotFoundException) {
            // The browser went between the lookup and the start.
        }
    }
}
