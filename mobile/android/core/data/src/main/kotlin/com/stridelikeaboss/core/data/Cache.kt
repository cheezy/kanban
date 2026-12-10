package com.stridelikeaboss.core.data

import android.content.Context
import android.database.sqlite.SQLiteException
import androidx.sqlite.db.SupportSQLiteDatabase
import com.stridelikeaboss.core.network.strideJson
import java.io.File
import java.io.IOException
import java.time.Clock
import java.time.DateTimeException
import java.time.Instant
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/**
 * The signed-in person's API responses, kept for reading offline: one Room
 * row per response with its fetch time, in app-private storage that backups
 * and device transfers leave out. Every call takes one lock and runs on the
 * cache's own dispatcher, so the app and the widget never see half a write.
 * docs/android-cache.md has the rules and why.
 */
public class Cache internal constructor(
    private val openDatabase: () -> StrideDatabase,
    private val storeExists: () -> Boolean,
    private val deleteStore: () -> Unit,
    private val scrubMarker: () -> File,
    private val dispatcher: CoroutineDispatcher,
    private val clock: Clock,
    private val scrub: (SupportSQLiteDatabase) -> Boolean = StoreScrub::run
) {
    private val lock = Mutex()
    private var database: StrideDatabase? = null
    private var wipes = 0L
    private var moments = 0L
    private val decided = HashMap<String, Long>()
    private var scrubOwed = false

    /** When a request sets out; hand it to [store] with the answer. */
    public suspend fun epoch(): CacheEpoch = lock.withLock { CacheEpoch(wipes, ++moments) }

    /**
     * Stores [value] under [key], replacing what was there, and drops the
     * oldest entries of a kind past its limit with their children.
     *
     * @throws CacheException.Superseded when a wipe, or the decision of the
     *   review [key] belongs to, came after [since].
     * @throws CacheException.ParentNotCached when [key] is a child whose parent is not cached.
     * @throws CacheException.Unavailable when the database cannot be used just now.
     */
    public suspend fun <T> store(value: T, key: CacheKey<T>, since: CacheEpoch, fetchedAt: Instant = clock.instant()) {
        val payload = strideJson.encodeToString(key.serializer, value)
        locked {
            if (since.wipes != wipes || since.moment < (key.reviewId?.let(decided::get) ?: 0L)) {
                throw CacheException.Superseded()
            }
            val db = open()
            val entry =
                CacheEntry(key.id, key.kind.slug, key.parent?.id, key.generation, fetchedAt.toEpochMilli(), payload)
            val removed = db.runInTransaction<Int> { write(db.cache(), key, entry) }
            if (key.reviewId != null && (removed > 0 || owesScrub())) scrubNow(db)
        }
    }

    /**
     * The entry under [key] with its fetch time, or null when nothing is
     * cached there. An entry that no longer decodes, say after a field
     * became required, is removed and reads as null.
     *
     * @throws CacheException.Unavailable when the database cannot be used just now.
     */
    public suspend fun <T> cached(key: CacheKey<T>): Cached<T>? = locked {
        val db = open()
        db.cache().entry(key.id)?.let { entry -> decode(db, key, entry) }
    }

    /**
     * Removes a decided review and its files from the cache and scrubs them
     * from the file, and refuses any answer for it that set out before now.
     *
     * @throws CacheException.Unavailable when the database cannot be used
     *   just now; the refusal holds all the same.
     */
    internal suspend fun forgetReview(taskId: Int) {
        val key = CacheKey.review(taskId)
        locked {
            decided[key.id] = ++moments
            val db = open()
            val removed = db.cache().removeWithChildren(key.id)
            if (removed > 0 || owesScrub()) scrubNow(db)
        }
    }

    /**
     * Forgets everything: on sign-out, on a refused sign-in and before a new
     * person signs in. Any answer that set out before the wipe is refused.
     * The file is deleted; when it cannot be, its rows are cleared and
     * scrubbed instead.
     *
     * @throws CacheException.Unavailable when the file could neither be
     *   deleted nor cleared; the scrub is owed, and stores that set out
     *   before the wipe stay refused.
     */
    public suspend fun wipe(): Unit = locked {
        wipes++
        decided.clear()
        database?.close()
        database = null
        deleteStore()
        if (storeExists()) clearInPlace() else forgiveScrub()
    }

    private fun <T> write(dao: CacheDao, key: CacheKey<T>, entry: CacheEntry): Int {
        val parent = key.parent
        if (parent != null && dao.entry(parent.id) == null) throw CacheException.ParentNotCached()
        dao.put(entry)
        val olderFiles = if (parent != null) dao.removeOtherGenerations(parent.id, key.generation) else 0
        val evicted = key.kind.limit?.let { limit ->
            dao.overLimit(key.kind.slug, key.id, limit - 1).sumOf { dao.removeWithChildren(it) }
        } ?: 0
        return olderFiles + evicted
    }

    private fun <T> decode(db: StrideDatabase, key: CacheKey<T>, entry: CacheEntry): Cached<T>? = try {
        Cached(strideJson.decodeFromString(key.serializer, entry.payload), Instant.ofEpochMilli(entry.fetchedAt))
    } catch (_: IllegalArgumentException) {
        drop(db, key)
    } catch (_: DateTimeException) {
        drop(db, key)
    }

    private fun drop(db: StrideDatabase, key: CacheKey<*>): Nothing? {
        db.cache().removeWithChildren(key.id)
        if (key.reviewId != null) scrubNow(db)
        return null
    }

    private fun clearInPlace() {
        try {
            val db = open()
            db.cache().clear()
            scrubNow(db)
        } catch (e: CacheException.Unavailable) {
            oweScrub()
            throw e
        } catch (e: SQLiteException) {
            oweScrub()
            throw CacheException.Unavailable(e)
        }
    }

    private fun open(): StrideDatabase = database ?: openOrReset().also { database = it }

    /** A cancellation is an [IllegalStateException] too; it is passed on, never read as a damaged file. */
    private fun openOrReset(): StrideDatabase {
        val failure = try {
            return openChecked()
        } catch (e: CancellationException) {
            throw e
        } catch (e: SQLiteException) {
            e
        } catch (e: IllegalStateException) {
            e
        }
        if (openFailure(failure) == OpenFailure.Keep) throw CacheException.Unavailable(failure)
        deleteStore()
        forgiveScrub()
        return try {
            openChecked()
        } catch (e: CancellationException) {
            throw e
        } catch (e: SQLiteException) {
            throw CacheException.Unavailable(e)
        } catch (e: IllegalStateException) {
            throw CacheException.Unavailable(e)
        }
    }

    /** Opens the file now, so a damaged one fails here rather than in a query. */
    private fun openChecked(): StrideDatabase {
        val db = openDatabase()
        try {
            db.openHelper.writableDatabase
        } catch (e: RuntimeException) {
            db.close()
            throw e
        }
        return db
    }

    private fun scrubNow(db: StrideDatabase) {
        if (scrub(db.openHelper.writableDatabase)) forgiveScrub() else oweScrub()
    }

    private fun owesScrub(): Boolean = scrubOwed || scrubMarker().exists()

    /** Owed in memory for this process, and in a marker file for the next launch when it can be written. */
    private fun oweScrub() {
        scrubOwed = true
        try {
            val marker = scrubMarker()
            marker.parentFile?.mkdirs()
            marker.createNewFile()
        } catch (_: IOException) {
            // The debt stays in memory; the next launch scrubs at its first review store.
        }
    }

    private fun forgiveScrub() {
        scrubOwed = false
        scrubMarker().delete()
    }

    private suspend fun <R> locked(block: () -> R): R = lock.withLock {
        withContext(dispatcher) {
            try {
                block()
            } catch (e: SQLiteException) {
                throw CacheException.Unavailable(e)
            }
        }
    }

    public companion object {
        /** The database's file name, which the backup rules leave out. */
        public const val DATABASE_NAME: String = "stride-cache.db"

        internal const val SCRUB_MARKER: String = "stride-cache.scrub-owed"

        /**
         * The app's one cache. Nothing is opened or written until the first
         * call. [dispatcher] runs its queries and must not be one that the API
         * client's threads can fill while they wait on a refresh, since a
         * refused refresh wipes the cache.
         */
        public fun create(context: Context, dispatcher: CoroutineDispatcher, clock: Clock = Clock.systemUTC()): Cache {
            val app = context.applicationContext
            return Cache(
                openDatabase = { StrideDatabase.build(app, DATABASE_NAME) },
                storeExists = { app.getDatabasePath(DATABASE_NAME).exists() },
                deleteStore = { app.deleteDatabase(DATABASE_NAME) },
                scrubMarker = { File(app.noBackupFilesDir, SCRUB_MARKER) },
                dispatcher = dispatcher,
                clock = clock
            )
        }
    }
}
