package com.stridelikeaboss.core.auth

import java.io.IOException
import java.security.GeneralSecurityException
import java.security.InvalidKeyException
import java.security.KeyStore
import java.security.ProviderException
import java.security.UnrecoverableKeyException
import kotlin.coroutines.cancellation.CancellationException

/**
 * What the token store makes of a Keystore failure, as [TokenCipher] defines
 * it: an [IOException] when the Keystore can't serve the call now, which keeps
 * the stored pair, and the [GeneralSecurityException] itself when the key or
 * the bytes are bad for good, which clears it.
 *
 * Older devices throw ProviderException, IllegalStateException or
 * IllegalArgumentException for a call they can't serve. Android 13 and later
 * wrap a refusal in an InvalidKeyException or UnrecoverableKeyException whose
 * cause says whether it may pass; [isTransient] reads that cause.
 */
internal fun keystoreFailure(failure: Exception, isTransient: (Throwable) -> Boolean): Exception = when (failure) {
    is ProviderException, is IllegalStateException, is IllegalArgumentException ->
        IOException("The Keystore refused", failure)

    is GeneralSecurityException ->
        if (failure.mayPass(isTransient)) IOException("The Keystore refused for now", failure) else failure

    else -> failure
}

/** Runs a Keystore call, sorting what it throws with [keystoreFailure]. */
internal inline fun <T> keystoreCall(noinline isTransient: (Throwable) -> Boolean, block: () -> T): T = try {
    block()
} catch (e: GeneralSecurityException) {
    throw keystoreFailure(e, isTransient)
} catch (e: ProviderException) {
    throw keystoreFailure(e, isTransient)
} catch (e: CancellationException) {
    // A CancellationException is an IllegalStateException; it must stay one.
    throw e
} catch (e: IllegalStateException) {
    throw keystoreFailure(e, isTransient)
} catch (e: IllegalArgumentException) {
    throw keystoreFailure(e, isTransient)
}

/**
 * Whether encrypting should replace the key after [failure]: only for a key
 * the Keystore can no longer use, never for a refusal that may pass.
 */
internal fun replacesKey(failure: GeneralSecurityException, isTransient: (Throwable) -> Boolean): Boolean =
    (failure is InvalidKeyException || failure is UnrecoverableKeyException) && !failure.mayPass(isTransient)

/**
 * Loads the Keystore. A failed load says nothing about the key, so it is an
 * [IOException]; left as getInstance's KeyStoreException (no provider) or
 * load's NoSuchAlgorithmException or CertificateException it would read as
 * "for good" and clear the store.
 */
internal fun loadKeyStore(load: () -> KeyStore): KeyStore = try {
    load()
} catch (e: GeneralSecurityException) {
    throw IOException("The Keystore could not be loaded", e)
}

private fun Throwable.mayPass(isTransient: (Throwable) -> Boolean): Boolean =
    generateSequence(cause) { it.cause }.any(isTransient)
