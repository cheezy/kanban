package com.stridelikeaboss.core.auth

import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.UserNotAuthenticatedException
import java.io.IOException
import java.security.GeneralSecurityException
import java.security.KeyStore
import java.security.PrivateKey
import java.security.ProviderException
import java.security.Signature
import java.util.Base64
import kotlin.coroutines.cancellation.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.withContext

/** Signs one approval; the app's is [ApprovalSigner], and a screen's tests pass a fake. */
public fun interface ApprovalSigning {
    /**
     * Signs the challenge [challenge] fetches, asking with [prompt]. [signIn]
     * runs the app's sign-in when the key is missing or invalidated.
     */
    public suspend fun sign(
        prompt: ApprovalPrompt,
        signIn: suspend () -> SignInResult,
        challenge: suspend () -> ApprovalChallenge
    ): ApprovalOutcome
}

/**
 * Signs an approval with the key [KeystoreApprovalKeyMaker] made at sign-in
 * (design §6.6, §7.5): the server's one-time challenge, after the person
 * unlocks the key through [BiometricUnlocker]. It never makes a key: when
 * there is none, or the Keystore has invalidated it, it asks for one new
 * sign-in, whose flow makes the next key, and never a second for one approval.
 */
public class ApprovalSigner internal constructor(
    private val keys: ApprovalKeySource,
    private val unlocker: BiometricUnlocker,
    private val dispatcher: CoroutineDispatcher
) : ApprovalSigning {
    /** [dispatcher] runs the Keystore calls, which block. */
    public constructor(unlocker: BiometricUnlocker, dispatcher: CoroutineDispatcher) :
        this(KeystoreApprovalKeySource(), unlocker, dispatcher)

    /**
     * Signs the challenge [challenge] fetches, asking with [prompt]. [signIn]
     * runs the app's OAuth sign-in, at most once. The challenge is fetched
     * once, after the key opens, and an exception it throws is passed on.
     */
    override suspend fun sign(
        prompt: ApprovalPrompt,
        signIn: suspend () -> SignInResult,
        challenge: suspend () -> ApprovalChallenge
    ): ApprovalOutcome {
        val signature = when (val key = openKey(signIn)) {
            is KeyAnswer.Open -> key.signature
            is KeyAnswer.Stop -> return key.outcome
        }
        val payload =
            ApprovalPayload.of(challenge()) ?: return ApprovalOutcome.Failed(ApprovalFailure.INVALID_CHALLENGE)
        return when (val unlocked = unlocker.unlock(signature, prompt)) {
            is UnlockResult.Unlocked -> signed(payload, unlocked.signature)
            UnlockResult.Cancelled -> ApprovalOutcome.Cancelled
            is UnlockResult.Failed -> ApprovalOutcome.Failed(unlocked.reason)
        }
    }

    /** The key ready to sign, after one new sign-in when there was none or it was invalidated. */
    private suspend fun openKey(signIn: suspend () -> SignInResult): KeyAnswer {
        when (val first = withContext(dispatcher) { keys.open() }) {
            is KeyOpening.Ready -> return KeyAnswer.Open(first.signature)
            KeyOpening.Unavailable -> return KeyAnswer.Stop(ApprovalOutcome.Failed(ApprovalFailure.FAILED))
            KeyOpening.Invalidated -> withContext(dispatcher) { keys.delete() }
            KeyOpening.Missing -> Unit
        }
        when (val signedIn = signIn()) {
            SignInResult.SignedIn -> Unit
            is SignInResult.Failed -> return KeyAnswer.Stop(signInFailure(signedIn.error))
        }
        // The key the sign-in just made is not replaced again: one approval asks for one sign-in.
        return when (val second = withContext(dispatcher) { keys.open() }) {
            is KeyOpening.Ready -> KeyAnswer.Open(second.signature)

            KeyOpening.Unavailable -> KeyAnswer.Stop(ApprovalOutcome.Failed(ApprovalFailure.FAILED))

            KeyOpening.Missing, KeyOpening.Invalidated -> KeyAnswer.Stop(
                ApprovalOutcome.Failed(ApprovalFailure.KEY_UNUSABLE)
            )
        }
    }

    private suspend fun signed(payload: ApprovalPayload, signature: Signature): ApprovalOutcome =
        withContext(dispatcher) {
            try {
                signature.update(payload.bytes)
                val der = signature.sign()
                val encoded = Base64.getUrlEncoder().withoutPadding().encodeToString(der)
                ApprovalOutcome.Signed(
                    SignedApproval(payload.taskId, payload.nonce, payload.reviewRequestedAt, encoded)
                )
            } catch (_: GeneralSecurityException) {
                ApprovalOutcome.Failed(ApprovalFailure.FAILED)
            } catch (_: ProviderException) {
                ApprovalOutcome.Failed(ApprovalFailure.FAILED)
            } catch (e: CancellationException) {
                throw e
            } catch (_: IllegalStateException) {
                ApprovalOutcome.Failed(ApprovalFailure.FAILED)
            } catch (_: IllegalArgumentException) {
                ApprovalOutcome.Failed(ApprovalFailure.FAILED)
            }
        }

    private fun signInFailure(error: SignInError): ApprovalOutcome = when (error) {
        SignInError.CANCELLED -> ApprovalOutcome.Cancelled
        else -> ApprovalOutcome.SignInFailed(error)
    }

    private sealed interface KeyAnswer {
        class Open(val signature: Signature) : KeyAnswer

        class Stop(val outcome: ApprovalOutcome) : KeyAnswer
    }
}

/** How one approval's signing ended. None holds a nonce, a key or a signature in its text. */
public sealed interface ApprovalOutcome {
    public class Signed(public val approval: SignedApproval) : ApprovalOutcome {
        override fun toString(): String = "Signed(redacted)"
    }

    /** The person closed the prompt or stopped the sign-in a new key needed. Nothing is wrong. */
    public data object Cancelled : ApprovalOutcome

    /** The new sign-in a missing or invalidated key needed did not finish. */
    public data class SignInFailed(val error: SignInError) : ApprovalOutcome

    public data class Failed(val reason: ApprovalFailure) : ApprovalOutcome
}

/** Why an approval could not be signed. */
public enum class ApprovalFailure {
    /** The challenge holds a value that could change the meaning of the signing string. */
    INVALID_CHALLENGE,

    /** The key the new sign-in made could not be opened either. */
    KEY_UNUSABLE,

    /** The prompt found no PIN, pattern or password set. */
    SCREEN_LOCK_NOT_SET,

    /** Android 9 or 10 with no fingerprint or face set up, where the key asks only for one. */
    BIOMETRIC_NOT_SET,

    /** Too many failed attempts; the person unlocks the device first. */
    LOCKED_OUT,

    /** The Keystore or the prompt refused for another reason. */
    FAILED
}

/** What the approve request sends. It prints as redacted, since it holds the nonce and the signature. */
public class SignedApproval(
    public val taskId: Int,
    public val nonce: String,
    public val reviewRequestedAt: String,
    /** ECDSA P-256 over SHA-256, DER-encoded, in unpadded base64url. */
    public val signature: String
) {
    override fun toString(): String = "SignedApproval(redacted)"
}

/** The stored approval key, opened for signing; the Keystore in the app, a software key in JVM tests. */
internal interface ApprovalKeySource {
    fun open(): KeyOpening

    /** Deletes the stored key; a key that cannot be deleted is left for the next sign-in to replace. */
    fun delete()
}

internal sealed interface KeyOpening {
    class Ready(val signature: Signature) : KeyOpening

    data object Missing : KeyOpening

    /** The Keystore can no longer use the key, as after the screen lock or a biometric it needed was removed. */
    data object Invalidated : KeyOpening

    /** The Keystore refused for now, which says nothing about the key. */
    data object Unavailable : KeyOpening
}

internal class KeystoreApprovalKeySource(
    private val loadStore: () -> KeyStore = { KeyStore.getInstance(ApprovalKeySpec.PROVIDER).apply { load(null) } },
    private val isTransient: (Throwable) -> Boolean = ::isTransientKeystoreError
) : ApprovalKeySource {
    override fun open(): KeyOpening = try {
        val key = loadKeyStore(loadStore).getKey(ApprovalKeySpec.ALIAS, null) as? PrivateKey
        key?.let { KeyOpening.Ready(Signature.getInstance(SIGNATURE_ALGORITHM).apply { initSign(it) }) }
            ?: KeyOpening.Missing
    } catch (e: GeneralSecurityException) {
        keyOpeningAfter(e, isTransient)
    } catch (_: IOException) {
        KeyOpening.Unavailable
    } catch (_: ProviderException) {
        KeyOpening.Unavailable
    } catch (e: CancellationException) {
        // A CancellationException is an IllegalStateException; it must stay one.
        throw e
    } catch (_: IllegalStateException) {
        KeyOpening.Unavailable
    } catch (_: IllegalArgumentException) {
        KeyOpening.Unavailable
    }

    override fun delete() {
        try {
            loadKeyStore(loadStore).deleteEntry(ApprovalKeySpec.ALIAS)
        } catch (_: GeneralSecurityException) {
            // Left in place: the sign-in's new key replaces it under the one alias.
        } catch (_: IOException) {
            // Left in place, as above.
        } catch (_: ProviderException) {
            // Left in place, as above.
        } catch (e: CancellationException) {
            throw e
        } catch (_: IllegalStateException) {
            // Left in place, as above.
        } catch (_: IllegalArgumentException) {
            // Left in place, as above.
        }
    }

    private companion object {
        const val SIGNATURE_ALGORITHM = "SHA256withECDSA"
    }
}

/**
 * What a Keystore failure while opening the key means: a key the Keystore can
 * no longer use asks for a new sign-in, and a refusal that may pass, or that
 * waits for the person, keeps the key.
 */
internal fun keyOpeningAfter(failure: GeneralSecurityException, isTransient: (Throwable) -> Boolean): KeyOpening =
    when {
        failure is KeyPermanentlyInvalidatedException -> KeyOpening.Invalidated
        failure is UserNotAuthenticatedException -> KeyOpening.Unavailable
        replacesKey(failure, isTransient) -> KeyOpening.Invalidated
        else -> KeyOpening.Unavailable
    }
