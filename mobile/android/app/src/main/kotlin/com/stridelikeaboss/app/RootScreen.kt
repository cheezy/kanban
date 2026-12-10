package com.stridelikeaboss.app

import com.stridelikeaboss.app.signin.SignInPhase

/** What fills the app's window, decided as the iOS app's RootScreen is. */
internal sealed interface RootScreen {
    /** The server refused this version; [storeLink] is where to get the update. */
    data class UpdateRequired(val storeLink: String) : RootScreen

    /** The Sign in screen, which also shows the locked panel. */
    data object SignIn : RootScreen

    /** The background alone, while the token store or the server has not answered. */
    data object Blank : RootScreen

    /** The navigation bar and its four destinations. */
    data object Shell : RootScreen

    companion object {
        /**
         * An outdated app shows Update required whatever else holds. Signed out
         * always shows Sign in, and the shell shows only once the server has
         * said the plan includes the app or could not say.
         */
        fun of(app: AppUiState, phase: SignInPhase): RootScreen = when (app) {
            is AppUiState.UpdateRequired -> UpdateRequired(app.storeLink)
            AppUiState.UpToDate -> of(phase)
        }

        private fun of(phase: SignInPhase): RootScreen = when (phase) {
            is SignInPhase.SignedOut, SignInPhase.SigningIn, SignInPhase.Locked -> SignIn
            SignInPhase.Starting -> Blank
            is SignInPhase.SignedIn -> if (phase.access == SignInPhase.Access.CHECKING) Blank else Shell
        }
    }
}
