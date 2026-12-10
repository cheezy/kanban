package com.stridelikeaboss.core.data

import android.database.sqlite.SQLiteException
import androidx.sqlite.db.SupportSQLiteDatabase

/**
 * Takes deleted rows out of the database file and its write-ahead log: a
 * checkpoint that empties the log, a rebuild of the file, which also clears
 * rows a connection without secure delete left behind, and the checkpoint
 * again for the rebuild's own log. Every step runs even when one before it
 * fails, and the answer says whether all of them finished; another
 * connection holding the file keeps the scrub short.
 */
internal object StoreScrub {
    fun run(db: SupportSQLiteDatabase): Boolean {
        val steps = listOf(checkpoint(db), vacuum(db), checkpoint(db))
        return steps.all { it }
    }

    /** `wal_checkpoint` answers busy, log frames and frames copied; busy 0 is a whole checkpoint. */
    private fun checkpoint(db: SupportSQLiteDatabase): Boolean = attempt {
        db.query("PRAGMA wal_checkpoint(TRUNCATE)").use { row -> row.moveToFirst() && row.getInt(0) == 0 }
    }

    private fun vacuum(db: SupportSQLiteDatabase): Boolean = attempt {
        db.execSQL("VACUUM")
        true
    }

    private inline fun attempt(step: () -> Boolean): Boolean = try {
        step()
    } catch (_: SQLiteException) {
        false
    }
}
