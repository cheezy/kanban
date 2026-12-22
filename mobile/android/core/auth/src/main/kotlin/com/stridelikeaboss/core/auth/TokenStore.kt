package com.stridelikeaboss.core.auth

import android.content.Context
import androidx.datastore.core.DataStore
import androidx.datastore.core.DataStoreFactory
import androidx.datastore.core.handlers.ReplaceFileCorruptionHandler
import java.io.File
import java.io.IOException
import java.security.GeneralSecurityException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map

/**
 * The device's token pair, kept in DataStore as AES-GCM ciphertext under a key
 * in the Android Keystore (design §9.3, §13). Only the app writes it, through
 * the one instance Hilt holds, since DataStore allows one per file.
 *
 * The file sits in [FOLDER] under the app's files, which the backup and data
 * extraction rules exclude from cloud backup and device transfer, on top of
 * `allowBackup="false"`. Uninstalling the app deletes both the file and its
 * Keystore key, so unlike the iOS Keychain nothing outlives the app and no
 * install marker is needed. A store that can't be decrypted anyway, such as a
 * file without its key, is cleared and reads as signed out. A Keystore or disk
 * error that may pass leaves the file alone and fails the call with
 * [TokenStoreException].
 */
public class TokenStore internal constructor(private val store: DataStore<StoredTokens>) :
    SessionTokens,
    SignInStore {
    /**
     * Whether a pair is stored: the current answer first, then each change.
     * When the store can't be read just now it fails with
     * [TokenStoreException] rather than claim a sign-out; collecting again
     * reads the file again.
     */
    override val signedIn: Flow<Boolean> = store.data
        .map { it.pair != null }
        .catch { e -> throw if (e is IOException) TokenStoreException(e) else e }
        .distinctUntilChanged()

    /** The stored pair, or null when signed out. */
    override suspend fun read(): TokenPair? = guarded { store.data.first().pair }

    /** Stores [pair] after a sign-in, replacing any pair stored before. */
    override suspend fun save(pair: TokenPair) {
        guarded { store.updateData { StoredTokens(pair) } }
    }

    /**
     * Replaces [previous] with [next] after a refresh, in one step: false, with
     * nothing changed, when the stored pair is no longer [previous] because
     * another refresh or a sign-out got there first. A cleared store never
     * comes back this way.
     */
    @SessionWriter
    override suspend fun rotate(previous: TokenPair, next: TokenPair): Boolean {
        var replaced = false
        guarded {
            store.updateData { current ->
                replaced = current.pair == previous
                if (replaced) StoredTokens(next) else current
            }
        }
        return replaced
    }

    /**
     * Removes every token. Clearing an empty store does nothing. DataStore
     * reads the file before it writes, so while the Keystore refuses this
     * fails with [TokenStoreException] and the tokens stay. The caller must
     * retry it: the API client's refused refresh tries three times, then never
     * sends the refused pair again in this process (W2828).
     */
    @SessionWriter
    override suspend fun clear() {
        removeAll()
    }

    /** [clear] for this module's [SessionClear], the sign-out the person asks for. */
    internal suspend fun removeAll() {
        guarded { store.updateData { StoredTokens(null) } }
    }

    private suspend fun <T> guarded(block: suspend () -> T): T = try {
        block()
    } catch (e: GeneralSecurityException) {
        throw TokenStoreException(e)
    } catch (e: IOException) {
        throw TokenStoreException(e)
    }

    public companion object {
        /** The folder under the app's files that holds the store, which the backup rules exclude. */
        public const val FOLDER: String = "auth"
        internal const val FILE_NAME = "tokens.bin"

        /** The app's one store. Call it once per process (Hilt's singleton does). */
        public fun create(context: Context): TokenStore =
            TokenStore(tokenDataStore(File(context.filesDir, "$FOLDER/$FILE_NAME"), KeystoreCipher()))
    }
}

/** The store could not be read or written: a disk or Keystore error, not a sign-out. */
public class TokenStoreException(cause: Throwable) : Exception("The token store failed", cause)

internal fun tokenDataStore(file: File, cipher: TokenCipher, scope: CoroutineScope? = null): DataStore<StoredTokens> {
    val serializer = TokenSerializer(cipher)
    val clearOnCorruption = ReplaceFileCorruptionHandler { serializer.defaultValue }
    return if (scope == null) {
        DataStoreFactory.create(serializer, clearOnCorruption) { file }
    } else {
        DataStoreFactory.create(serializer, clearOnCorruption, scope = scope) { file }
    }
}
