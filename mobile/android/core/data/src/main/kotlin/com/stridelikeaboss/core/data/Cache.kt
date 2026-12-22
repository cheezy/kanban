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
    removalsFile: () -> File,
    private val dispatcher: CoroutineDispatcher,
    private val clock: Clock,
    private val scrub: (SupportSQLiteDatabase) -> Boolean = StoreScrub::run
) {
    private val lock = Mutex()
    private var database: StrideDatabase? = null
    private var wipes = 0L
    private var moments = 0L
    private val decided = HashMap<String, Long>()

    /** When each entry a 404 removed was forgotten, which refuses a store of it that set out before. */
    private val forgotten = HashMap<String, Long>()

    private val unremoved = OwedRemovals(removalsFile)

    /** The newest review queue given since the last wipe, which refuses a late store of a review it left out. */
    private var queue: QueueAnswer? = null

    /** When the newest queue that left out each review the newest queue lists set out. */
    private val leftOut = HashMap<String, Long>()

    /** The newest epoch moment each cached review was stored with, which a store with an older one never lowers. */
    private val stored = HashMap<String, Long>()
    private var scrubOwed = false

    /** When a request sets out; hand it to [store] with the answer. */
    public suspend fun epoch(): CacheEpoch = lock.withLock { CacheEpoch(wipes, ++moments) }

    /**
     * Stores [value] under [key], replacing what was there, and drops the
     * oldest entries of a kind past its limit with their children.
     *
     * @throws CacheException.Superseded when a wipe, or a decision or queue dropping its review, followed [since].
     * @throws CacheException.ParentNotCached when [key] is a child whose parent is not cached.
     * @throws CacheException.Unavailable when the database cannot be used just now.
     */
    public suspend fun <T> store(value: T, key: CacheKey<T>, since: CacheEpoch, fetchedAt: Instant = clock.instant()) {
        val payload = strideJson.encodeToString(key.serializer, value)
        locked {
            if (since.wipes != wipes || isOvertaken(key.reviewId, since.moment) || isForgotten(key.id, since.moment)) {
                throw CacheException.Superseded()
            }
            val db = open()
            val entry =
                CacheEntry(key.id, key.kind.slug, key.parent?.id, key.generation, fetchedAt.toEpochMilli(), payload)
            val evicted = db.runInTransaction<Written> { write(db.cache(), key, entry) }
            unremoved.settle(key.id)
            evicted.ids.forEach(stored::remove)
            if (key.kind == CacheKind.Review) stored[key.id] = maxOf(stored[key.id] ?: Long.MIN_VALUE, since.moment)
            if (key.reviewId != null && (evicted.rows > 0 || owesScrub())) scrubNow(db)
        }
    }

    /**
     * The entry under [key] with its fetch time, or null when nothing is
     * cached there or a 404 forgot it. An entry that no longer decodes, say
     * after a field became required, is removed and reads as null.
     *
     * @throws CacheException.Unavailable when the database cannot be used just now.
     */
    public suspend fun <T> cached(key: CacheKey<T>): Cached<T>? = locked {
        val db = open()
        if (key.id in unremoved) removeForgotten(db, key)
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
            stored.remove(key.id)
            val db = open()
            val removed = db.cache().removeWithChildren(key.id)
            if (removed > 0 || owesScrub()) scrubNow(db)
        }
    }

    /**
     * Removes a task the server no longer has on the person's boards, and
     * refuses any answer for it that set out before now.
     *
     * @throws CacheException.Unavailable when the database cannot be used
     *   just now; the refusal holds, and the task reads as missing.
     */
    internal suspend fun forgetTask(taskId: Int): Unit = forget(CacheKey.task(taskId))

    /**
     * Removes a target the person may no longer view, on [forgetTask]'s terms.
     *
     * @throws CacheException.Unavailable when the database cannot be used
     *   just now; the refusal holds, and the target reads as missing.
     */
    internal suspend fun forgetTarget(targetId: Int): Unit = forget(CacheKey.target(targetId))

    /**
     * Removes a goal that is archived or gone, on [forgetTask]'s terms.
     *
     * @throws CacheException.Unavailable when the database cannot be used
     *   just now; the refusal holds, and the goal reads as missing.
     */
    internal suspend fun forgetGoal(goalId: Int): Unit = forget(CacheKey.goal(goalId))

    /** Deletes the whole file when the row can be neither removed nor noted for the next launch, as on a full disk. */
    private suspend fun forget(key: CacheKey<*>): Unit = locked {
        forgotten[key.id] = ++moments
        var safe = unremoved.add(key.id)
        try {
            removeForgotten(open(), key)
            safe = true
        } finally {
            if (!safe) closeAndDelete()
        }
    }

    private fun closeAndDelete() {
        database?.close()
        database = null
        deleteStore()
    }

    private fun removeForgotten(db: StrideDatabase, key: CacheKey<*>) {
        db.cache().removeWithChildren(key.id)
        unremoved.settle(key.id)
    }

    /**
     * Removes a board the server no longer shows the person: its columns go,
     * the saved boards list loses it, and any answer for either that set out
     * before now is refused, so an older list cannot bring it back.
     *
     * @throws CacheException.Unavailable when the database cannot be used just now; the refusal holds all the same.
     */
    internal suspend fun forgetBoard(boardId: Int) {
        val columns = BoardColumn.entries.map { column -> CacheKey.boardColumn(boardId, column.apiName).id }
        locked {
            val moment = ++moments
            (columns + CacheKey.boards.id).forEach { id -> forgotten[id] = moment }
            val db = open()
            db.runInTransaction<Unit> {
                columns.forEach { id -> db.cache().removeWithChildren(id) }
                dropFromBoards(db, boardId)
            }
        }
    }

    /** Rewrites the saved boards list without [boardId], keeping its fetch time; a list that no longer decodes goes. */
    private fun dropFromBoards(db: StrideDatabase, boardId: Int) {
        val key = CacheKey.boards
        val entry = db.cache().entry(key.id) ?: return
        val kept = decode(db, key, entry) ?: return
        val left = kept.value.copy(`data` = kept.value.`data`.filterNot { board -> board.id == boardId })
        db.cache().put(entry.copy(payload = strideJson.encodeToString(key.serializer, left)))
    }

    private fun isForgotten(id: String, moment: Long): Boolean = moment < (forgotten[id] ?: Long.MIN_VALUE)

    /**
     * Removes each cached review, with its files, whose task the review queue
     * that set out at [since] no longer lists, and refuses a later store of one
     * that set out before it. A queue older than one already given removes
     * nothing; a review stored with a later epoch stays (iOS `forgetReviews`).
     *
     * @throws CacheException.Unavailable when the database cannot be used just now; the refusal holds all the same.
     */
    internal suspend fun forgetReviews(notIn: Set<Int>, since: CacheEpoch): Unit = locked {
        val listed = recordQueue(notIn, since) ?: return@locked
        val db = open()
        val leaving = db.cache().topLevel(CacheKind.Review.slug).filter { id ->
            id !in listed && (stored[id] ?: Long.MIN_VALUE) < since.moment
        }
        val removed = db.runInTransaction<Int> { leaving.sumOf { id -> db.cache().removeWithChildren(id) } }
        leaving.forEach(stored::remove)
        if (removed > 0 || owesScrub()) scrubNow(db)
    }

    /**
     * Records a review queue that a newer answer overtook before it showed,
     * so a store of a review it left out that set out before it is still
     * refused. It removes nothing: the newer queue decides what stays.
     */
    internal suspend fun noteOvertakenQueue(listing: Set<Int>, since: CacheEpoch) {
        lock.withLock { recordQueue(listing, since) }
    }

    /**
     * Records the reviews a queue left out, and returns the ids it lists when
     * it is the newest queue, or null. An older queue only records, against
     * the reviews the newest lists, that it left them out. A queue from before
     * a wipe needs no check of its own: moments never go back, so every review
     * stored since is newer and stays.
     */
    private fun recordQueue(taskIds: Set<Int>, since: CacheEpoch): Set<String>? {
        val listed = taskIds.mapTo(HashSet()) { taskId -> CacheKey.review(taskId).id }
        val newest = queue
        if (newest != null && since.moment < newest.moment) {
            noteLeftOut(newest.listed - listed, since.moment)
            return null
        }
        if (newest != null) noteLeftOut(listed - newest.listed, newest.moment)
        queue = QueueAnswer(since.moment, listed)
        return listed
    }

    private fun noteLeftOut(reviews: Set<String>, moment: Long) {
        reviews.forEach { review -> leftOut[review] = maxOf(leftOut[review] ?: Long.MIN_VALUE, moment) }
    }

    /** Whether a store of [reviewId] that set out at [moment] came before its decision or a queue that left it out. */
    private fun isOvertaken(reviewId: String?, moment: Long): Boolean {
        if (reviewId == null) return false
        if (moment < (decided[reviewId] ?: Long.MIN_VALUE)) return true
        if (moment < (leftOut[reviewId] ?: Long.MIN_VALUE)) return true
        val newest = queue ?: return false
        return reviewId !in newest.listed && moment < newest.moment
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
        forgotten.clear()
        queue = null
        leftOut.clear()
        stored.clear()
        closeAndDelete()
        if (storeExists()) clearInPlace() else forgiveScrub()
        unremoved.clear()
    }

    private fun <T> write(dao: CacheDao, key: CacheKey<T>, entry: CacheEntry): Written {
        val parent = key.parent
        if (parent != null && dao.entry(parent.id) == null) throw CacheException.ParentNotCached()
        dao.put(entry)
        val olderFiles = if (parent != null) dao.removeOtherGenerations(parent.id, key.generation) else 0
        val evicted = key.kind.limit?.let { limit -> dao.overLimit(key.kind.slug, key.id, limit - 1) }.orEmpty()
        return Written(evicted, olderFiles + evicted.sumOf { dao.removeWithChildren(it) })
    }

    /** The top-level entries a store evicted, and how many rows went with them and the older files. */
    private class Written(val ids: List<String>, val rows: Int)

    private class QueueAnswer(val moment: Long, val listed: Set<String>)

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
        internal const val REMOVALS_FILE: String = "stride-cache.removals-owed"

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
                removalsFile = { File(app.noBackupFilesDir, REMOVALS_FILE) },
                dispatcher = dispatcher,
                clock = clock
            )
        }
    }
}
