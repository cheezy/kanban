package com.stridelikeaboss.core.data

import android.content.Context
import android.database.sqlite.SQLiteDatabaseCorruptException
import android.database.sqlite.SQLiteException
import androidx.room.Database
import androidx.room.Room
import androidx.room.RoomDatabase

/**
 * The cache's database. Everything in it can be fetched again, so a schema
 * change between app versions, up or down, drops the tables and starts empty
 * rather than migrating. Android builds SQLite to overwrite what it deletes
 * (secure delete), and [StoreScrub]'s rebuild clears the rest.
 */
@Database(entities = [CacheEntry::class], version = 1, exportSchema = true)
internal abstract class StrideDatabase : RoomDatabase() {
    abstract fun cache(): CacheDao

    companion object {
        fun build(context: Context, name: String): StrideDatabase =
            Room.databaseBuilder(context, StrideDatabase::class.java, name)
                .fallbackToDestructiveMigration(dropAllTables = true)
                .build()
    }
}

/** What a database that failed to open is: one to delete and open again, or one to keep. */
internal enum class OpenFailure { Reset, Keep }

/**
 * A damaged file, or a schema Room cannot vouch for at the same version, is
 * reset. Any other SQLite failure (a file it may not read, a full or busy
 * disk) keeps the file, since it may read again later. [error] is the
 * [SQLiteException] or Room's [IllegalStateException] the open threw, never
 * a cancellation, which [Cache] passes on before it asks.
 */
internal fun openFailure(error: RuntimeException): OpenFailure = when (error) {
    is SQLiteDatabaseCorruptException -> OpenFailure.Reset
    is IllegalStateException -> OpenFailure.Reset
    else -> OpenFailure.Keep
}
