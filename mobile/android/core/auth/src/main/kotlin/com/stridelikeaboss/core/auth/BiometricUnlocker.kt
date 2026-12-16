package com.stridelikeaboss.core.auth

import android.os.Build
import androidx.biometric.BiometricManager.Authenticators.BIOMETRIC_STRONG
import androidx.biometric.BiometricManager.Authenticators.DEVICE_CREDENTIAL
import androidx.biometric.BiometricPrompt
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.Lifecycle
import java.security.Signature
import kotlin.coroutines.resume
import kotlinx.coroutines.CancellableContinuation
import kotlinx.coroutines.suspendCancellableCoroutine

/** The prompt's text, which the app gives from its strings: core:auth holds none. */
public data class ApprovalPrompt(
    /** "Approve W2701". */
    val title: String,
    val subtitle: String?,
    /** The line under the subtitle, as "Moves it to Done and lets 3 waiting tasks start." */
    val description: String?,
    /** The button that closes the prompt, shown only on Android 9 and 10, where no screen lock is offered. */
    val cancel: String
)

/**
 * Asks the person to unlock the approval key for one signature. The app's one
 * is [BiometricPromptUnlocker]; JVM tests pass a fake that signs with a
 * software key, since the Android Keystore runs only on a device.
 */
public fun interface BiometricUnlocker {
    public suspend fun unlock(signature: Signature, prompt: ApprovalPrompt): UnlockResult
}

/** How one prompt ended. */
public sealed interface UnlockResult {
    /** The person unlocked the key: [signature] signs once. */
    public class Unlocked(public val signature: Signature) : UnlockResult {
        override fun toString(): String = "Unlocked(redacted)"
    }

    /** The person closed the prompt, or the system did. Nothing is wrong. */
    public data object Cancelled : UnlockResult

    public data class Failed(val reason: ApprovalFailure) : UnlockResult
}

/**
 * Unlocks the key with BiometricPrompt over a `CryptoObject`, so the Keystore
 * signs only after the person's strong biometric or, from Android 11, their
 * screen lock. Android 9 and 10 cannot unlock a key that asks at every use
 * with the screen lock, so there the prompt offers a biometric and Cancel.
 * An activity that is not started shows no prompt, which ends as a cancel.
 */
public class BiometricPromptUnlocker internal constructor(
    private val activity: FragmentActivity,
    private val sdk: Int
) : BiometricUnlocker {
    public constructor(activity: FragmentActivity) : this(activity, Build.VERSION.SDK_INT)

    override suspend fun unlock(signature: Signature, prompt: ApprovalPrompt): UnlockResult =
        suspendCancellableCoroutine { continuation ->
            val main = activity.mainExecutor
            val callback =
                object : BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                        continuation.finish(unlockedWith(result.cryptoObject?.signature))
                    }

                    override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                        continuation.finish(unlockResult(errorCode))
                    }
                }
            // BiometricPrompt is made and shown on the main thread, which it requires.
            main.execute {
                if (!continuation.isActive) return@execute
                // authenticate() returns with no callback once the activity has
                // saved its state, so a stopped or replaced activity ends the
                // prompt here rather than leave the approval waiting for good.
                if (!activity.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) {
                    continuation.finish(UnlockResult.Cancelled)
                    return@execute
                }
                val biometricPrompt = BiometricPrompt(activity, main, callback)
                continuation.invokeOnCancellation { main.execute { biometricPrompt.cancelAuthentication() } }
                biometricPrompt.authenticate(promptInfo(prompt, sdk), BiometricPrompt.CryptoObject(signature))
            }
        }

    private fun CancellableContinuation<UnlockResult>.finish(result: UnlockResult) {
        if (isActive) resume(result)
    }
}

/** The prompt for [sdk]: Android 11 and later offer the screen lock beside a strong biometric. */
internal fun promptInfo(prompt: ApprovalPrompt, sdk: Int): BiometricPrompt.PromptInfo {
    val builder = BiometricPrompt.PromptInfo.Builder()
        .setTitle(prompt.title)
        .setSubtitle(prompt.subtitle)
        .setDescription(prompt.description)
    if (sdk >= Build.VERSION_CODES.R) {
        builder.setAllowedAuthenticators(BIOMETRIC_STRONG or DEVICE_CREDENTIAL)
    } else {
        builder.setAllowedAuthenticators(BIOMETRIC_STRONG).setNegativeButtonText(prompt.cancel)
    }
    return builder.build()
}

/** A prompt that succeeded without the signature it was given unlocked nothing. */
internal fun unlockedWith(signature: Signature?): UnlockResult =
    signature?.let(UnlockResult::Unlocked) ?: UnlockResult.Failed(ApprovalFailure.FAILED)

/** What a BiometricPrompt error code means for an approval; a closed prompt is never an error. */
internal fun unlockResult(errorCode: Int): UnlockResult = when (errorCode) {
    BiometricPrompt.ERROR_USER_CANCELED,
    BiometricPrompt.ERROR_NEGATIVE_BUTTON,
    BiometricPrompt.ERROR_CANCELED -> UnlockResult.Cancelled

    BiometricPrompt.ERROR_NO_DEVICE_CREDENTIAL -> UnlockResult.Failed(ApprovalFailure.SCREEN_LOCK_NOT_SET)

    BiometricPrompt.ERROR_NO_BIOMETRICS -> UnlockResult.Failed(ApprovalFailure.BIOMETRIC_NOT_SET)

    BiometricPrompt.ERROR_LOCKOUT,
    BiometricPrompt.ERROR_LOCKOUT_PERMANENT -> UnlockResult.Failed(ApprovalFailure.LOCKED_OUT)

    else -> UnlockResult.Failed(ApprovalFailure.FAILED)
}
