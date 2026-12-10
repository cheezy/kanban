package com.stridelikeaboss.app.signin

import androidx.annotation.StringRes
import com.stridelikeaboss.core.auth.ApprovalUnlock
import com.stridelikeaboss.core.auth.SignInError
import com.stridelikeaboss.core.designsystem.R as DesignR

/** Where the device is between not signed in and signed in with the app unlocked. */
internal sealed interface SignInPhase {
    /** The token store has not answered yet. */
    data object Starting : SignInPhase

    /** Not signed in; [error] is why the last attempt failed, null when none did or it was cancelled. */
    data class SignedOut(val error: SignInError? = null) : SignInPhase

    /** An attempt is running: the key, the browser, the exchange. */
    data object SigningIn : SignInPhase

    /** Signed in, and the plan does not include the app. */
    data object Locked : SignInPhase

    data class SignedIn(val access: Access) : SignInPhase

    /** What the server said about the plan of a signed-in person. */
    enum class Access {
        /** Not asked yet, or the answer is on its way. */
        CHECKING,
        UNLOCKED,

        /** The server could not be asked; the app carries on and asks again. */
        UNKNOWN
    }
}

/** What the Sign in screen shows. */
internal data class SignInUiState(val phase: SignInPhase = SignInPhase.Starting, val unlock: ApprovalUnlock) {
    /** Whether the Sign in screen takes the app's place. */
    val showsScreen: Boolean
        get() = phase is SignInPhase.SignedOut || phase == SignInPhase.SigningIn || phase == SignInPhase.Locked

    val isSigningIn: Boolean get() = phase == SignInPhase.SigningIn

    /** The locked panel takes the Sign in button's place. */
    val isLocked: Boolean get() = phase == SignInPhase.Locked

    /** The first point names what this device approves with, or will once a missing biometric is added. */
    @get:StringRes
    val reviewPoint: Int
        get() = when (unlock) {
            ApprovalUnlock.BIOMETRIC, ApprovalUnlock.BIOMETRIC_MISSING -> DesignR.string.sign_in_point_review_biometric
            ApprovalUnlock.DEVICE_CREDENTIAL -> DesignR.string.sign_in_point_review_device_credential
        }

    /** Why the last attempt failed; a cancelled one says nothing. */
    @get:StringRes
    val problem: Int?
        get() = when ((phase as? SignInPhase.SignedOut)?.error) {
            SignInError.NETWORK -> DesignR.string.sign_in_network_error
            SignInError.SCREEN_LOCK_NOT_SET -> DesignR.string.sign_in_screen_lock_required
            SignInError.BIOMETRIC_NOT_SET -> DesignR.string.sign_in_biometric_required
            SignInError.FAILED -> DesignR.string.sign_in_failed
            SignInError.CANCELLED, null -> null
        }
}
