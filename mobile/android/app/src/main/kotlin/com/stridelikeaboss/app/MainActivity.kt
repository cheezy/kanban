package com.stridelikeaboss.app

import android.content.ActivityNotFoundException
import android.content.Intent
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
import com.stridelikeaboss.feature.now.NowDestination
import com.stridelikeaboss.feature.now.NowNavigator
import com.stridelikeaboss.feature.now.NowRoute
import com.stridelikeaboss.feature.now.NowViewModel
import com.stridelikeaboss.feature.review.DiffRoute
import com.stridelikeaboss.feature.review.DiffViewModel
import com.stridelikeaboss.feature.review.ReviewDecisionRequest
import com.stridelikeaboss.feature.review.ReviewQueueRoute
import com.stridelikeaboss.feature.review.ReviewQueueViewModel
import com.stridelikeaboss.feature.review.ReviewRoute
import com.stridelikeaboss.feature.review.ReviewViewModel
import dagger.hilt.android.AndroidEntryPoint
import kotlinx.coroutines.launch

/**
 * The app's single activity. It shows the Sign in screen until the device is
 * signed in and its plan includes the app, then the shell, and the Update
 * required screen once the server refuses this version, as the shell's view
 * model decides. It opens the browser for the sign-in view model, opens what
 * a Now card names, and tells the sign-in view model and the shell when the
 * app comes to the front and leaves it.
 */
@AndroidEntryPoint
internal class MainActivity : ComponentActivity() {
    private val app: AppViewModel by viewModels()
    private val signIn: SignInViewModel by viewModels()
    private val shell: ShellViewModel by viewModels()
    private val now: NowViewModel by viewModels()
    private val review: ReviewQueueViewModel by viewModels()
    private val reviewDetail: ReviewViewModel by viewModels()
    private val diff: DiffViewModel by viewModels()
    internal val navigator = NowNavigator { destination ->
        when (destination) {
            is NowDestination.Review -> shell.openReview(destination.taskId)
            is NowDestination.Backlog -> shell.openBacklog(destination.boardId)
            is NowDestination.Web -> start(WebFallback.customTab(this, destination.url))
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        shell.follow(app.uiState, signIn.uiState, now, review)
        setContent {
            val screen by shell.screen.collectAsStateWithLifecycle()
            val signInState by signIn.uiState.collectAsStateWithLifecycle()
            val shellState by shell.uiState.collectAsStateWithLifecycle()
            StrideTheme {
                StrideApp(
                    screen = screen,
                    signIn = signInState,
                    signInActions = signIn,
                    shell = shellState,
                    shellActions = shell.actions,
                    onOpenStore = { link -> openStore(link) },
                    now = { NowRoute(now, navigator) },
                    review = { wide -> ReviewQueueRoute(review, wide) },
                    reviewDetail = { taskId ->
                        ReviewRoute(reviewDetail, taskId, onOpenFile = shell::openReviewFile, onDecide = ::decide)
                    },
                    reviewFile = { taskId, index -> DiffRoute(diff, taskId, index, onBack = { shell.actions.back() }) }
                )
            }
        }
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) { signIn.effects.collect { effect -> run(effect) } }
        }
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) { diff.title.collect(shell::showFileName) }
        }
    }

    override fun onStart() {
        super.onStart()
        signIn.onForeground()
        shell.onForeground()
    }

    override fun onStop() {
        // A stop for a new configuration, as when its window is resized beside
        // the browser, is not the app leaving the front.
        if (!isChangingConfigurations) {
            signIn.onBackground()
            shell.onBackground()
        }
        super.onStop()
    }

    /**
     * Where a decision goes once the approval flow is built; until then the
     * review's view model keeps both buttons disabled, so none arrives.
     */
    @Suppress("UnusedParameter")
    private fun decide(request: ReviewDecisionRequest) = Unit

    private fun run(effect: SignInEffect) {
        when (effect) {
            is SignInEffect.OpenAuthorizePage -> signIn.onAuthorizePage(signIn.browser.open(this, effect.url))
            is SignInEffect.OpenWebPage -> openWebPage(effect.url)
        }
    }

    /** In a named browser. */
    private fun openWebPage(url: String) {
        start(WebFallback.intent(this, url))
    }

    /** Starts [intent], when there is one; with no browser installed the screen stays as it is. */
    private fun start(intent: Intent?) {
        if (intent == null) return
        try {
            startActivity(intent)
        } catch (_: ActivityNotFoundException) {
            // The browser went between the lookup and the start.
        }
    }
}
