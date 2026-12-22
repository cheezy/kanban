package com.stridelikeaboss.core.data

import android.content.Context
import androidx.sqlite.db.SupportSQLiteDatabase
import androidx.test.core.app.ApplicationProvider
import java.io.File
import java.time.Clock
import java.time.Instant
import java.time.ZoneOffset
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.serialization.builtins.serializer
import org.junit.rules.ExternalResource

/**
 * A cache on a real database file in the test's own app folder, run on
 * threads of its own: Room refuses a query on the main thread, which a
 * Robolectric test runs on. There are several, so the cache's lock, not one
 * thread, is what keeps its calls apart.
 */
internal class CacheRule : ExternalResource() {
    val context: Context = ApplicationProvider.getApplicationContext()
    private lateinit var executor: ExecutorService
    lateinit var dispatcher: CoroutineDispatcher
        private set

    val storeFile: File get() = context.getDatabasePath(Cache.DATABASE_NAME)
    val marker: File get() = File(context.noBackupFilesDir, Cache.SCRUB_MARKER)
    val removals: File get() = File(context.noBackupFilesDir, Cache.REMOVALS_FILE)

    override fun before() {
        executor = Executors.newFixedThreadPool(THREADS)
        dispatcher = executor.asCoroutineDispatcher()
    }

    override fun after() {
        executor.shutdownNow()
    }

    /** The app's cache, with the parts a test replaces. */
    fun cache(
        scrub: (SupportSQLiteDatabase) -> Boolean = StoreScrub::run,
        deleteStore: () -> Unit = { context.deleteDatabase(Cache.DATABASE_NAME) },
        openDatabase: () -> StrideDatabase = { StrideDatabase.build(context, Cache.DATABASE_NAME) },
        scrubMarker: () -> File = { marker },
        removalsFile: () -> File = { removals }
    ): Cache = Cache(
        openDatabase = openDatabase,
        storeExists = { storeFile.exists() },
        deleteStore = deleteStore,
        scrubMarker = scrubMarker,
        removalsFile = removalsFile,
        dispatcher = dispatcher,
        clock = Clock.fixed(NOW, ZoneOffset.UTC),
        scrub = scrub
    )

    /** The database's files, its log included, whose bytes hold [text]. */
    fun filesHolding(text: String): List<String> {
        val folder = requireNotNull(storeFile.parentFile)
        val needle = text.toByteArray()
        return folder.listFiles().orEmpty()
            .filter { it.name.startsWith(Cache.DATABASE_NAME) && contains(it.readBytes(), needle) }
            .map { it.name }
    }

    private fun contains(haystack: ByteArray, needle: ByteArray): Boolean =
        (0..haystack.size - needle.size).any { start -> needle.indices.all { haystack[start + it] == needle[it] } }

    companion object {
        val NOW: Instant = Instant.parse("2026-12-10T09:30:00Z")
        private const val THREADS = 4
    }
}

/** A key of [kind] holding plain text, so a test can store any kind without its response. */
internal fun textKey(
    kind: CacheKind,
    id: String,
    parent: CacheKey<*>? = null,
    generation: String? = null
): CacheKey<String> = CacheKey(kind, id, String.serializer(), parent, generation)

/** A review's text key under the same row id as [CacheKey.review], so [Cache.forgetReview] reaches it. */
internal fun reviewText(taskId: Int): CacheKey<String> = textKey(CacheKind.Review, "$taskId")

internal fun fileText(taskId: Int, index: Int, version: String): CacheKey<String> =
    textKey(CacheKind.ReviewFile, "$taskId/$index/$version", parent = reviewText(taskId), generation = version)

/** Runs [block] and returns the [E] it throws; fails when it throws nothing or something else. */
internal suspend inline fun <reified E : Throwable> failure(block: () -> Unit): E {
    val thrown = try {
        block()
        null
    } catch (e: Throwable) {
        e
    }
    if (thrown is E) return thrown
    throw AssertionError("expected ${E::class.simpleName}, got $thrown", thrown)
}

/**
 * Runs [block] and returns what it answers; fails, naming the [CacheException]
 * it threw, when it throws one. A refusal thrown on the cache's own thread
 * carries no line of the test, so the failure is raised here, in the test.
 */
internal suspend inline fun <T> succeeds(block: () -> T): T = try {
    block()
} catch (e: CacheException) {
    throw AssertionError("expected no failure, got $e", e)
}
