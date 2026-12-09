package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.auth.SessionTokens
import com.stridelikeaboss.core.auth.SessionWriter
import com.stridelikeaboss.core.auth.TokenPair
import com.stridelikeaboss.core.auth.TokenStoreException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/**
 * Gives requests the pair to send, and replaces one the server refused.
 *
 * The server revokes the device when a refresh token is used twice. So however
 * many requests ask at once, a refused token is refreshed once, under one
 * lock; the refresh is not repeated; and a new pair the store does not take is
 * kept in memory and stored later. Cancelling the request that started a
 * refresh does not stop it, since its answer must be kept. iOS's
 * `RefreshCoordinator` is its twin.
 *
 * Its calls come from OkHttp's blocking interceptor and authenticator, each
 * holding a thread of the API client's dispatcher, so it runs on [confined],
 * a thread of its own: on the client's dispatcher, callers holding every
 * thread would wait for a free one for ever.
 */
@OptIn(SessionWriter::class)
internal class RefreshCoordinator(
    private val tokens: SessionTokens,
    private val refresher: TokenRefresher,
    private val cleanups: Set<SessionCleanup>,
    private val confined: CoroutineDispatcher
) {
    private val mutex = Mutex()

    /** A new pair the store has not taken yet, and the stored pair it replaces. */
    private var unsaved: Unsaved? = null

    /**
     * The pair the server refused to refresh, kept when clearing the store
     * failed too, so it is never sent again; each later ask tries the clear
     * again. After a restart the pair is read as signed in until its next
     * refused refresh clears it.
     */
    private var refusedPair: TokenPair? = null

    /** The pair to send a request with. */
    suspend fun current(): TokenPair = locked { session() }

    /**
     * The pair to repeat a request with, after the server refused
     * [refusedAccessToken]: the current one when another request already
     * replaced it, otherwise a refreshed one.
     */
    suspend fun replacing(refusedAccessToken: String): TokenPair = locked {
        val pair = session()
        if (pair.accessToken != refusedAccessToken) pair else refresh(pair)
    }

    private suspend fun <T> locked(block: suspend () -> T): T = withContext(confined + NonCancellable) {
        mutex.withLock { block() }
    }

    private suspend fun session(): TokenPair {
        val stored = read() ?: throw SessionException.SignedOut()
        if (stored == refusedPair) {
            // The sign-out is finished once the store lets go of the pair, which
            // a passing Keystore refusal may allow now.
            if (clearStore()) refusedPair = null
            throw SessionException.SignedOut()
        }
        val held = unsaved ?: return stored
        if (held.replaced != stored) {
            // A sign-out or a new sign-in came first.
            unsaved = null
            return stored
        }
        return when (save(held)) {
            Save.SAVED -> held.pair
            Save.STORE_CHANGED -> session()
            Save.NOT_NOW -> held.pair
        }
    }

    private suspend fun refresh(pair: TokenPair): TokenPair {
        val stored = unsaved?.replaced ?: pair
        return when (val outcome = refresher.refresh(pair.refreshToken)) {
            is RefreshOutcome.Refreshed -> {
                unsaved = Unsaved(replaced = stored, pair = outcome.pair)
                session()
            }

            RefreshOutcome.Refused -> {
                unsaved = null
                if (!stillStored(stored)) return session()
                signOut(stored)
                throw SessionException.SignedOut()
            }

            RefreshOutcome.Unavailable -> throw SessionException.RefreshUnavailable()
        }
    }

    private suspend fun save(held: Unsaved): Save = try {
        val saved = tokens.rotate(held.replaced, held.pair)
        unsaved = null
        if (saved) Save.SAVED else Save.STORE_CHANGED
    } catch (e: TokenStoreException) {
        Save.NOT_NOW
    }

    /**
     * Ends the sign-in the server refused: clears the store, trying again a
     * bounded number of times since a Keystore refusal can pass, then every
     * cleanup, each even when another fails.
     */
    private suspend fun signOut(stored: TokenPair) {
        if (!clearStore()) refusedPair = stored
        for (cleanup in cleanups) {
            try {
                cleanup.clearForSignOut()
            } catch (e: Exception) {
                // The other cleanups still run; this one is retried at the next
                // sign-out. A CancellationException is caught too: the refresh
                // runs NonCancellable, so it is the cleanup's own, not the caller's.
            }
        }
    }

    /**
     * Whether the store still holds the refused pair: a sign-out or a new
     * sign-in that came during the refresh is not cleared. A store that
     * cannot be read is taken to hold it, so the clear is still tried.
     */
    private suspend fun stillStored(pair: TokenPair): Boolean = try {
        tokens.read() == pair
    } catch (e: TokenStoreException) {
        true
    }

    private suspend fun clearStore(): Boolean {
        repeat(CLEAR_TRIES) { attempt ->
            if (attempt > 0) delay(CLEAR_PAUSE_MILLIS)
            try {
                tokens.clear()
                return true
            } catch (e: TokenStoreException) {
                // Tried again after the pause, which gives a passing Keystore refusal time to pass.
            }
        }
        return false
    }

    private suspend fun read(): TokenPair? = try {
        tokens.read()
    } catch (e: TokenStoreException) {
        throw SessionException.TokenStoreUnavailable()
    }

    private data class Unsaved(val replaced: TokenPair, val pair: TokenPair)

    private enum class Save { SAVED, STORE_CHANGED, NOT_NOW }

    internal companion object {
        const val CLEAR_TRIES = 3
        const val CLEAR_PAUSE_MILLIS = 100L
    }
}
