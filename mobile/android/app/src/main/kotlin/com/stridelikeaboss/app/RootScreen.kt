package com.stridelikeaboss.app

import com.stridelikeaboss.app.signin.SignInPhase
import com.stridelikeaboss.feature.settings.notify.NotifyGate

/** What fills the app's window, decided as the iOS app's RootScreen is. */
internal sealed interface RootScreen {
    /** The server refused this version; [storeLink] is where to get the update. */
    data class UpdateRequired(val storeLink: String) : RootScreen

    /** The Sign in screen, which also shows the locked panel. */
    data object SignIn : RootScreen

    /** The background alone, while the token store, the server or the device's notification answer is not read. */
    data object Blank : RootScreen

    /** Turn on notifications, which shows once on a device, before the shell. */
    data object Notify : RootScreen

    /** The navigation bar and its four destinations. */
    data object Shell : RootScreen

    companion object {
        /**
         * An outdated app shows Update required whatever else holds. Signed out
         * always shows Sign in, and the shell shows only once the server has
         * said the plan includes the app or could not say, and Turn on
         * notifications, as [gate] says it stands, has been answered.
         */
        fun of(app: AppUiState, phase: SignInPhase, gate: NotifyGate): RootScreen = when (app) {
            is AppUiState.UpdateRequired -> UpdateRequired(app.storeLink)
            AppUiState.UpToDate -> of(phase, gate)
        }

        private fun of(phase: SignInPhase, gate: NotifyGate): RootScreen = when (phase) {
            is SignInPhase.SignedOut, SignInPhase.SigningIn, SignInPhase.Locked -> SignIn
            SignInPhase.Starting -> Blank
            is SignInPhase.SignedIn -> if (phase.access == SignInPhase.Access.CHECKING) Blank else of(gate)
        }

        private fun of(gate: NotifyGate): RootScreen = when (gate) {
            NotifyGate.READING -> Blank
            NotifyGate.ASK -> Notify
            NotifyGate.ANSWERED -> Shell
        }
    }
}
