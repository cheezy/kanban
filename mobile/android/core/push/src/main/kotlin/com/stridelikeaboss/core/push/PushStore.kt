package com.stridelikeaboss.core.push

import android.content.Context
import androidx.datastore.core.DataStore
import androidx.datastore.core.DataStoreFactory
import androidx.datastore.core.handlers.ReplaceFileCorruptionHandler
import java.io.File
import java.io.IOException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.first

/**
 * What the app keeps about pushes, in a DataStore file under [FOLDER], which
 * the backup rules exclude: a restored digest would name another device's
 * token. A damaged file reads as empty, so the prompt asks again and the token
 * is sent again.
 */
public class PushStore internal constructor(private val store: DataStore<StoredPush>) : NotifyAnswers {
    override suspend fun answer(): NotifyAnswer? = guarded { store.data.first().answer }

    override suspend fun record(answer: NotifyAnswer) {
        guarded { store.updateData { it.copy(answer = answer) } }
    }

    /** The digest of the token the server has, or null when it has none of ours. */
    internal suspend fun digest(): String? = guarded { store.data.first().digest }

    /**
     * Keeps [digest] if [stillCurrent] says so when the write runs. DataStore
     * runs one write at a time, so a [forgetDigest] either comes later and
     * removes it, or came first and is seen here.
     */
    internal suspend fun recordDigest(digest: String, stillCurrent: () -> Boolean) {
        guarded { store.updateData { if (stillCurrent()) it.copy(digest = digest) else it } }
    }

    /** Drops the digest, and says whether a deletion is owed: a digest dropped here owes one too. */
    internal suspend fun forgetDigest(): Boolean = guarded {
        store.updateData { it.copy(digest = null, deletionOwed = it.deletionOwed || it.digest != null) }.deletionOwed
    }

    /** Remembers, across starts, that Firebase's token is to be deleted when the session ends. */
    internal suspend fun oweDeletion() {
        guarded { store.updateData { it.copy(deletionOwed = true) } }
    }

    /** Firebase's token is gone; nothing changes unless [stillCurrent] says so when the write runs. */
    internal suspend fun deletionDone(stillCurrent: () -> Boolean) {
        guarded { store.updateData { if (stillCurrent()) it.copy(deletionOwed = false) else it } }
    }

    private suspend fun <T> guarded(block: suspend () -> T): T = try {
        block()
    } catch (e: IOException) {
        throw PushStoreException(e)
    }

    public companion object {
        /** The folder under the app's files that holds the store, which the backup rules exclude. */
        public const val FOLDER: String = "push"
        internal const val FILE_NAME = "push.bin"

        /** The app's one store. Call it once per process (Hilt's singleton does). */
        public fun create(context: Context): PushStore =
            PushStore(pushDataStore(File(context.filesDir, "$FOLDER/$FILE_NAME")))
    }
}

/** The push store could not be read or written just now. */
public class PushStoreException(cause: Throwable) : Exception("The push store failed", cause)

internal fun pushDataStore(file: File, scope: CoroutineScope? = null): DataStore<StoredPush> {
    val emptyOnDamage = ReplaceFileCorruptionHandler { PushSerializer.defaultValue }
    return if (scope == null) {
        DataStoreFactory.create(PushSerializer, emptyOnDamage) { file }
    } else {
        DataStoreFactory.create(PushSerializer, emptyOnDamage, scope = scope) { file }
    }
}
