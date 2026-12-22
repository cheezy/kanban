package com.stridelikeaboss.core.auth

import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

/** Ends the session on this device, for the sign-out the person asks for. */
public fun interface SessionClear {
    /** Whether the tokens are gone: false while the store refuses, which leaves the device signed in. */
    public suspend fun clear(): Boolean

    public companion object {
        /** The app's one, over its token store and the Keystore's approval key; [dispatcher] runs the Keystore calls. */
        public fun create(tokens: TokenStore, dispatcher: CoroutineDispatcher): SessionClear =
            StoredSessionClear(tokens::removeAll, KeystoreApprovalKeySource(), dispatcher)
    }
}

/**
 * Deletes the approval key, then the tokens. The key goes first, since the app
 * offers a new sign-in, which makes a new key, as soon as the tokens are gone.
 * A key that will not go keeps no one signed in: the next sign-in replaces it.
 */
internal class StoredSessionClear(
    private val clearTokens: suspend () -> Unit,
    private val keys: ApprovalKeySource,
    private val dispatcher: CoroutineDispatcher
) : SessionClear {
    override suspend fun clear(): Boolean {
        retried { withContext(dispatcher) { keys.delete() } }
        return retried(::tokensCleared)
    }

    private suspend fun tokensCleared(): Boolean = try {
        clearTokens()
        true
    } catch (_: TokenStoreException) {
        false
    }

    /** A Keystore refusal can pass, so [step] is tried [TRIES] times with a short pause between. */
    private suspend fun retried(step: suspend () -> Boolean): Boolean {
        repeat(TRIES - 1) {
            if (step()) return true
            delay(PAUSE_MILLIS)
        }
        return step()
    }

    internal companion object {
        const val TRIES = 3
        const val PAUSE_MILLIS = 100L
    }
}
