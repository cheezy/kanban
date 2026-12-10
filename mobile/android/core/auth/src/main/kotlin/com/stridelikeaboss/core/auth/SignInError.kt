package com.stridelikeaboss.core.auth

/** Why a sign-in did not finish. */
public enum class SignInError {
    /** The person closed the browser or pressed Cancel on the authorize page, which is no failure to show. */
    CANCELLED,

    /** The server could not be reached. */
    NETWORK,

    /** The device has no screen lock, which the approval key needs. */
    SCREEN_LOCK_NOT_SET,

    /**
     * Android 9 or 10 with no fingerprint or face set up: the approval key
     * there can ask for the person on every use only by a biometric.
     */
    BIOMETRIC_NOT_SET,

    /** Anything else: a refused code, a callback that is not the attempt's, a store that would not save. */
    FAILED
}

/** A step of the sign-in failed. It holds no part of a request or an answer, which carry the code and tokens. */
public class SignInException(public val error: SignInError) : Exception("The sign-in did not finish")

/** How one sign-in ended. */
public sealed interface SignInResult {
    /** The token pair is stored. */
    public data object SignedIn : SignInResult

    public data class Failed(val error: SignInError) : SignInResult
}
