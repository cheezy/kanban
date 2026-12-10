package com.stridelikeaboss.core.data

import android.database.sqlite.SQLiteDatabase
import androidx.test.ext.junit.runners.AndroidJUnit4
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withContext
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class StoreScrubTest {
    @get:Rule
    internal val rule = CacheRule()

    @Test
    fun `a scrub with nothing in its way reports it finished`() = runTest {
        val db = openedDatabase()

        val finished = withContext(rule.dispatcher) { StoreScrub.run(db.openHelper.writableDatabase) }

        assertTrue(finished)
    }

    @Test
    fun `a scrub held short by another connection reports it`() = runTest {
        val db = openedDatabase()
        val other = SQLiteDatabase.openDatabase(rule.storeFile.path, null, SQLiteDatabase.OPEN_READWRITE)
        other.beginTransactionNonExclusive()
        try {
            other.execSQL("UPDATE cache_entry SET fetched_at = fetched_at")

            val finished = withContext(rule.dispatcher) { StoreScrub.run(db.openHelper.writableDatabase) }

            assertFalse(finished)
        } finally {
            other.endTransaction()
            other.close()
        }
    }

    @Test
    fun `a scrub clears rows another connection deleted without zeroing them`() = runTest {
        val db = openedDatabase()
        SQLiteDatabase.openDatabase(rule.storeFile.path, null, SQLiteDatabase.OPEN_READWRITE).use { other ->
            other.rawQuery("PRAGMA secure_delete = OFF", null).use { it.moveToFirst() }
            other.execSQL(
                "INSERT INTO cache_entry (id, kind, parent_id, generation, fetched_at, payload) " +
                    "VALUES ('left', 'review', NULL, NULL, 0, '$SECRET')"
            )
            other.execSQL("DELETE FROM cache_entry WHERE id = 'left'")
        }

        withContext(rule.dispatcher) { StoreScrub.run(db.openHelper.writableDatabase) }

        assertEquals(emptyList<String>(), rule.filesHolding(SECRET))
    }

    private suspend fun openedDatabase(): StrideDatabase {
        val cache = rule.cache()
        cache.store("review", reviewText(1), cache.epoch())
        return withContext(rule.dispatcher) {
            StrideDatabase.build(rule.context, Cache.DATABASE_NAME).also { it.openHelper.writableDatabase }
        }
    }

    private companion object {
        const val SECRET = "row-another-connection-left-behind"
    }
}
