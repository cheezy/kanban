package com.stridelikeaboss.core.data

import android.database.sqlite.SQLiteCantOpenDatabaseException
import android.database.sqlite.SQLiteDatabaseCorruptException
import android.database.sqlite.SQLiteDiskIOException
import android.database.sqlite.SQLiteFullException
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

/** Which open failures reset the store and which keep it. */
@RunWith(AndroidJUnit4::class)
class OpenFailureTest {
    @Test
    fun `a damaged file is reset`() {
        assertEquals(OpenFailure.Reset, openFailure(SQLiteDatabaseCorruptException("file is not a database")))
    }

    @Test
    fun `a schema Room cannot vouch for is reset`() {
        assertEquals(OpenFailure.Reset, openFailure(IllegalStateException("Room cannot verify the data integrity")))
    }

    @Test
    fun `a file it may not open is kept`() {
        assertEquals(OpenFailure.Keep, openFailure(SQLiteCantOpenDatabaseException("unable to open database file")))
    }

    @Test
    fun `a disk that fails to read is kept`() {
        assertEquals(OpenFailure.Keep, openFailure(SQLiteDiskIOException("disk I/O error")))
    }

    @Test
    fun `a full disk is kept`() {
        assertEquals(OpenFailure.Keep, openFailure(SQLiteFullException("database or disk is full")))
    }
}
