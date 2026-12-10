package com.stridelikeaboss.app.signin

import androidx.compose.runtime.Stable
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.stridelikeaboss.core.auth.AuthorizeBrowser
import com.stridelikeaboss.core.auth.SignInError
import com.stridelikeaboss.core.auth.SignInResult
import com.stridelikeaboss.core.auth.TokenStoreException
import com.stridelikeaboss.core.network.AppAccess
import dagger.hilt.android.lifecycle.HiltViewModel
import java.util.Optional
import javax.inject.Inject
import javax.inject.Provider
import kotlin.jvm.optionals.getOrNull
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/** What the Sign in screen's buttons do. */
@Stable
internal interface SignInActions {
    fun onSignIn()

    fun onCreateAccount()

    fun onSeePlans()
}

/**
 * Signs the device in and decides what stands in the app's place until it is
 * signed in and unlocked, as the iOS app's SignInModel does. The token store
 * alone says whether the device is signed in: a finished sign-in shows once
 * the store holds its pair, and a sign-out anywhere shows Sign in again.
 */
@HiltViewModel
internal class SignInViewModel(private val services: SignInServices) :
    ViewModel(),
    SignInActions {
    @Inject
    constructor(app: Provider<SignInServices>, stub: Optional<StubSignInSource>, launch: SavedStateHandle) :
        this(stub.getOrNull()?.services(launch.get<String>(STUB_EXTRA)) ?: app.get())

    private val state = MutableStateFlow(SignInUiState(unlock = services.security.approvalUnlock()))
    val uiState: StateFlow<SignInUiState> = state.asStateFlow()

    private val effectsChannel = Channel<SignInEffect>(Channel.BUFFERED)
    val effects: Flow<SignInEffect> = effectsChannel.receiveAsFlow()

    /** What the activity opens the authorize page with. */
    val browser: AuthorizeBrowser get() = services.browser

    private var attempt: Job? = null
    private var storeWatch: Job? = null
    private var accessCheck: Job? = null
    private var browserWait = BrowserWait.NONE

    /**
     * The app came to the front. It starts watching the token store, or
     * watches it again after a read that failed; asks about the plan again
     * when the last answer was locked or none; and ends a sign-in whose
     * browser the person closed.
     */
    fun onForeground() {
        if (storeWatch?.isActive != true) storeWatch = viewModelScope.launch { watchStore() }
        val unlock = services.security.approvalUnlock()
        state.update { it.copy(unlock = unlock) }
        val phase = state.value.phase
        if (phase == SignInPhase.Locked || phase == SignInPhase.SignedIn(SignInPhase.Access.UNKNOWN)) checkAccess()
        if (browserWait == BrowserWait.LEFT) services.flow.browserClosed()
    }

    /** The app left the front: for the browser, when a sign-in has just opened it. */
    fun onBackground() {
        if (browserWait == BrowserWait.OPENED) browserWait = BrowserWait.LEFT
    }

    override fun onSignIn() {
        if (state.value.phase !is SignInPhase.SignedOut) return
        setPhase(SignInPhase.SigningIn)
        attempt = viewModelScope.launch {
            val result = services.flow.signIn(services.device(), ::openAuthorizePage)
            browserWait = BrowserWait.NONE
            // A sign-in that worked shows when the store says so, in storeChanged.
            if (result is SignInResult.Failed && state.value.phase == SignInPhase.SigningIn) {
                setPhase(SignInPhase.SignedOut(result.error.takeUnless { it == SignInError.CANCELLED }))
            }
        }
    }

    /** Whether a browser took the authorize page the activity was asked to open. */
    fun onAuthorizePage(opened: Boolean) {
        // A browser that answers at once has already ended the attempt.
        if (attempt?.isActive != true) return
        if (opened) browserWait = BrowserWait.OPENED else services.flow.browserUnavailable()
    }

    override fun onCreateAccount() {
        effectsChannel.trySend(SignInEffect.OpenWebPage(services.web.signUp))
    }

    override fun onSeePlans() {
        effectsChannel.trySend(SignInEffect.OpenWebPage(services.web.pricing))
    }

    private fun openAuthorizePage(url: String) {
        val sent = effectsChannel.trySend(SignInEffect.OpenAuthorizePage(url))
        if (sent.isFailure) services.flow.browserUnavailable()
    }

    private suspend fun watchStore() {
        try {
            services.signedIn.collect { signedIn -> storeChanged(signedIn) }
        } catch (_: TokenStoreException) {
            // The store could not be read just now, which is no sign-out: the
            // screen stays as it is, and the next return to the front reads again.
        }
    }

    private fun storeChanged(signedIn: Boolean) {
        val phase = state.value.phase
        when {
            signedIn && (phase is SignInPhase.SignedIn || phase == SignInPhase.Locked) -> Unit

            signedIn -> {
                setPhase(SignInPhase.SignedIn(SignInPhase.Access.CHECKING))
                checkAccess()
            }

            phase is SignInPhase.SignedOut || phase == SignInPhase.SigningIn -> Unit

            else -> {
                accessCheck?.cancel()
                setPhase(SignInPhase.SignedOut())
            }
        }
    }

    /** Asks whether the plan includes the app. A sign-out meanwhile cancels the ask, so its answer is dropped. */
    private fun checkAccess() {
        accessCheck?.cancel()
        accessCheck = viewModelScope.launch {
            val access = services.access.load()
            ensureActive()
            accessAnswered(access)
        }
    }

    private fun accessAnswered(access: AppAccess) {
        when (access) {
            AppAccess.UNLOCKED -> setPhase(SignInPhase.SignedIn(SignInPhase.Access.UNLOCKED))

            AppAccess.LOCKED -> setPhase(SignInPhase.Locked)

            // No answer: a locked person stays locked, and anyone else carries on signed in.
            AppAccess.UNKNOWN ->
                if (!state.value.isLocked) setPhase(SignInPhase.SignedIn(SignInPhase.Access.UNKNOWN))
        }
    }

    private fun setPhase(phase: SignInPhase) {
        state.update { it.copy(phase = phase) }
    }

    /** Where a sign-in's browser is, so a return to the app with no callback reads as a cancel. */
    private enum class BrowserWait {
        NONE,

        /** The browser took the page and the app is still in front. */
        OPENED,

        /** The app left the front for the browser. */
        LEFT
    }

    companion object {
        /** The launch extra a debug build's tests name a stub sign-in with. */
        const val STUB_EXTRA = "stride.stubSignIn"
    }
}
