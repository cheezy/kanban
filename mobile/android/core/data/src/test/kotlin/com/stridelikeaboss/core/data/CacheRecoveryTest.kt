package com.stridelikeaboss.core.data

import android.database.sqlite.SQLiteCantOpenDatabaseException
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteDatabaseCorruptException
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.io.File
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * What the cache does when its file or a step on it fails, and what its scrubs
 * leave: no byte of what it removed, and no scrub when nothing was removed.
 */
@RunWith(AndroidJUnit4::class)
class CacheRecoveryTest {
    @get:Rule
    internal val rule = CacheRule()

    @Test
    fun `a corrupt store is reset`() = runTest {
        rule.storeFile.parentFile?.mkdirs()
        rule.storeFile.writeBytes(ByteArray(GARBAGE) { 0x5A })
        var opens = 0
        val cache = rule.cache(
            openDatabase = {
                opens++
                // Android's own error handler deletes a file it finds corrupt as it opens, so the open throws it here.
                if (opens == 1) throw SQLiteDatabaseCorruptException("database disk image is malformed")
                StrideDatabase.build(rule.context, Cache.DATABASE_NAME)
            }
        )

        assertNull(succeeds { cache.cached(reviewText(REVIEW)) })
        cache.store("review", reviewText(REVIEW), cache.epoch())
        assertEquals("review", cache.cached(reviewText(REVIEW))?.value)
    }

    @Test
    fun `a store with another schema at the same version is reset`() = runTest {
        foreignStore(version = 1)
        val cache = rule.cache()

        assertNull(succeeds { cache.cached(reviewText(REVIEW)) })
        cache.store("review", reviewText(REVIEW), cache.epoch())
        assertEquals("review", cache.cached(reviewText(REVIEW))?.value)
    }

    @Test
    fun `a store from a newer schema is reset`() = runTest {
        foreignStore(version = 2)
        val cache = rule.cache()

        assertNull(succeeds { cache.cached(reviewText(REVIEW)) })
        cache.store("review", reviewText(REVIEW), cache.epoch())
        assertEquals("review", cache.cached(reviewText(REVIEW))?.value)
        assertEquals("the foreign table is dropped", emptyList<String>(), tablesNamed("notes"))
    }

    @Test
    fun `an open cancelled is passed on and keeps the file`() = runTest {
        val first = rule.cache()
        first.store("review", reviewText(REVIEW), first.epoch())
        val cache = rule.cache(openDatabase = { throw CancellationException("cancelled") })

        failure<CancellationException> { cache.cached(reviewText(REVIEW)) }
        assertTrue("the file is kept", rule.storeFile.exists())
    }

    @Test
    fun `an open cancelled after a reset is passed on`() = runTest {
        var opens = 0
        val cache = rule.cache(
            openDatabase = {
                opens++
                if (opens == 1) throw IllegalStateException("Room cannot verify the data integrity")
                throw CancellationException("cancelled")
            }
        )

        failure<CancellationException> { cache.cached(reviewText(REVIEW)) }
    }

    @Test
    fun `a store it cannot open is kept, not reset`() = runTest {
        val first = rule.cache()
        first.store("review", reviewText(REVIEW), first.epoch())
        val saved = rule.storeFile.readBytes()
        val cache = rule.cache(openDatabase = { throw SQLiteCantOpenDatabaseException("unable to open database file") })

        failure<CacheException.Unavailable> { cache.cached(reviewText(REVIEW)) }
        assertTrue("the file is kept", rule.storeFile.exists())
        assertArrayEquals(saved, rule.storeFile.readBytes())
    }

    @Test
    fun `a store that still fails after its reset is unavailable`() = runTest {
        val cache = rule.cache(openDatabase = { throw IllegalStateException("Room cannot verify the data integrity") })

        failure<CacheException.Unavailable> { cache.cached(reviewText(REVIEW)) }
    }

    @Test
    fun `a wipe that cannot delete the files still empties them`() = runTest {
        val scrubs = mutableListOf<Boolean>()
        val cache = rule.cache(deleteStore = {}, scrub = { db -> StoreScrub.run(db).also(scrubs::add) })
        cache.store("review", reviewText(REVIEW), cache.epoch())

        cache.wipe()

        assertTrue(rule.storeFile.exists())
        assertNull(cache.cached(reviewText(REVIEW)))
        assertEquals(listOf(true), scrubs)
        assertFalse(rule.marker.exists())
    }

    @Test
    fun `a wipe that can neither delete nor clear fails owes the scrub and still refuses earlier stores`() = runTest {
        var opens = 0
        val cache = rule.cache(
            deleteStore = {},
            openDatabase = {
                opens++
                if (opens > 1) throw SQLiteCantOpenDatabaseException("unable to open database file")
                StrideDatabase.build(rule.context, Cache.DATABASE_NAME)
            }
        )
        val before = cache.epoch()
        cache.store("review", reviewText(REVIEW), before)

        failure<CacheException.Unavailable> { cache.wipe() }
        assertTrue("the scrub is owed", rule.marker.exists())
        failure<CacheException.Superseded> { cache.store("late", reviewText(OTHER), before) }
    }

    @Test
    fun `a forgotten review leaves no byte in the file or its log`() = runTest {
        val cache = rule.cache()
        val epoch = cache.epoch()
        cache.store("review $SECRET", reviewText(REVIEW), epoch)
        cache.store("diff $SECRET", fileText(REVIEW, 0, "v1"), epoch)

        cache.forgetReview(REVIEW)

        assertEquals(emptyList<String>(), rule.filesHolding(SECRET))
    }

    @Test
    fun `a review that no longer decodes leaves no byte in the file or its log`() = runTest {
        val cache = rule.cache()
        cache.store("review $SECRET", reviewText(REVIEW), cache.epoch())

        assertNull(cache.cached(CacheKey.review(REVIEW)))
        assertEquals(emptyList<String>(), rule.filesHolding(SECRET))
    }

    @Test
    fun `a newer files version leaves no byte of the older files`() = runTest {
        val cache = rule.cache()
        val epoch = cache.epoch()
        cache.store("review", reviewText(REVIEW), epoch)
        cache.store("diff $SECRET", fileText(REVIEW, 0, "v1"), epoch)

        cache.store("diff", fileText(REVIEW, 0, "v2"), epoch)

        assertEquals(emptyList<String>(), rule.filesHolding(SECRET))
    }

    @Test
    fun `a scrub stopped short is still owed after a relaunch`() = runTest {
        val short = rule.cache(scrub = { false })
        val epoch = short.epoch()
        short.store("review", reviewText(REVIEW), epoch)
        short.forgetReview(REVIEW)
        assertTrue("the scrub is owed", rule.marker.exists())

        var scrubs = 0
        val relaunched = rule.cache(
            scrub = {
                scrubs++
                true
            }
        )
        relaunched.store("other", reviewText(OTHER), relaunched.epoch())

        assertEquals(1, scrubs)
        assertFalse("the debt is paid", rule.marker.exists())
    }

    @Test
    fun `a scrub owed is not paid by a store outside the reviews`() = runTest {
        var scrubs = 0
        val cache = rule.cache(
            scrub = {
                scrubs++
                false
            }
        )
        cache.store("review", reviewText(REVIEW), cache.epoch())
        cache.forgetReview(REVIEW)
        assertTrue("the scrub is owed", rule.marker.exists())

        cache.store("list", textKey(CacheKind.Decisions, "me"), cache.epoch())

        assertEquals(1, scrubs)
    }

    @Test
    fun `a scrub owed with no marker still runs at the next review store`() = runTest {
        val blocked = File(rule.context.cacheDir, "not-a-folder").apply { writeText("file") }
        var scrubs = 0
        val cache = rule.cache(
            scrubMarker = { File(blocked, Cache.SCRUB_MARKER) },
            scrub = {
                scrubs++
                scrubs > 1
            }
        )
        cache.store("review", reviewText(REVIEW), cache.epoch())
        cache.forgetReview(REVIEW)

        cache.store("other", reviewText(OTHER), cache.epoch())

        assertEquals(2, scrubs)
    }

    @Test
    fun `forgetting a review that is not cached runs no scrub`() = runTest {
        var scrubs = 0
        val cache = rule.cache(
            scrub = {
                scrubs++
                true
            }
        )

        cache.forgetReview(REVIEW)

        assertEquals(0, scrubs)
    }

    /** A database at [version] with a table Room did not make. */
    private fun foreignStore(version: Int) {
        rule.storeFile.parentFile?.mkdirs()
        SQLiteDatabase.openOrCreateDatabase(rule.storeFile, null).use { db ->
            db.execSQL("CREATE TABLE notes (body TEXT)")
            db.execSQL("INSERT INTO notes VALUES ('$SECRET')")
            db.version = version
        }
    }

    /** The tables in the store's file called [name]. */
    private fun tablesNamed(name: String): List<String> =
        SQLiteDatabase.openDatabase(rule.storeFile.path, null, SQLiteDatabase.OPEN_READONLY).use { db ->
            db.rawQuery("SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?", arrayOf(name)).use { rows ->
                buildList { while (rows.moveToNext()) add(rows.getString(0)) }
            }
        }

    private companion object {
        const val REVIEW = 7
        const val OTHER = 8
        const val GARBAGE = 8192
        const val SECRET = "diff-line-that-must-leave-the-phone"
    }
}
