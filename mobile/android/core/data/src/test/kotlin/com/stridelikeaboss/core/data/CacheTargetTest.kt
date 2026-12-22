package com.stridelikeaboss.core.data

import android.database.sqlite.SQLiteCantOpenDatabaseException
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import java.io.File
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class CacheTargetTest {
    @get:Rule
    internal val rule = CacheRule()

    private val api = FixtureStrideApi()

    @Test
    fun `forgetting a target removes it`() = runTest {
        val cache = rule.cache()
        cache.store(api.getMyTarget(TARGET), CacheKey.target(TARGET), cache.epoch())

        cache.forgetTarget(TARGET)

        assertNull(cache.cached(CacheKey.target(TARGET)))
    }

    @Test
    fun `a target load that set out before the target was forgotten is refused`() = runTest {
        val cache = rule.cache()
        val before = cache.epoch()

        cache.forgetTarget(TARGET)

        failure<CacheException.Superseded> { cache.store(api.getMyTarget(TARGET), CacheKey.target(TARGET), before) }
        assertNull(cache.cached(CacheKey.target(TARGET)))
    }

    @Test
    fun `a target load that set out after the forget is kept`() = runTest {
        val cache = rule.cache()
        cache.forgetTarget(TARGET)

        succeeds { cache.store(api.getMyTarget(TARGET), CacheKey.target(TARGET), cache.epoch()) }

        assertNotNull(cache.cached(CacheKey.target(TARGET)))
    }

    @Test
    fun `forgetting one target leaves other loads alone`() = runTest {
        val cache = rule.cache()
        val before = cache.epoch()
        cache.store(api.getMyTarget(OTHER), CacheKey.target(OTHER), before)

        cache.forgetTarget(TARGET)
        succeeds { cache.store(api.getMyTarget(OTHER), CacheKey.target(OTHER), before) }

        assertNotNull(cache.cached(CacheKey.target(OTHER)))
    }

    @Test
    fun `forgetting a target leaves the saved targets list`() = runTest {
        val cache = rule.cache()
        cache.store(api.listMyTargets(), CacheKey.targets, cache.epoch())

        cache.forgetTarget(TARGET)

        assertNotNull(cache.cached(CacheKey.targets))
    }

    @Test
    fun `a target forgotten while the database is shut reads as missing once it opens`() = runTest {
        val cache = forgottenWhileShut()

        assertNull(succeeds { cache.cached(CacheKey.target(TARGET)) })
    }

    @Test
    fun `a read removes the row the shut database kept`() = runTest {
        forgottenWhileShut().cached(CacheKey.target(TARGET))

        assertNull(rule.cache().cached(CacheKey.target(TARGET)))
    }

    @Test
    fun `a load after a forget the database missed is kept`() = runTest {
        val cache = forgottenWhileShut()

        succeeds { cache.store(api.getMyTarget(TARGET), CacheKey.target(TARGET), cache.epoch()) }

        assertNotNull(cache.cached(CacheKey.target(TARGET)))
    }

    @Test
    fun `a target forgotten while the database is shut stays missing at the next launch`() = runTest {
        forgottenWhileShut()

        val relaunched = rule.cache()

        assertNull(relaunched.cached(CacheKey.target(TARGET)))
        assertNotNull(relaunched.cached(CacheKey.target(OTHER)))
    }

    @Test
    fun `two targets forgotten while the database is shut both stay missing at the next launch`() = runTest {
        forgottenWhileShut(TARGET, OTHER)

        val relaunched = rule.cache()

        assertNull(relaunched.cached(CacheKey.target(TARGET)))
        assertNull(relaunched.cached(CacheKey.target(OTHER)))
    }

    @Test
    fun `a load at the next launch is kept over the removal it owed`() = runTest {
        forgottenWhileShut()
        val relaunched = rule.cache()

        relaunched.store(api.getMyTarget(TARGET), CacheKey.target(TARGET), relaunched.epoch())

        assertNotNull(rule.cache().cached(CacheKey.target(TARGET)))
    }

    @Test
    fun `a removal the database took leaves nothing owed`() = runTest {
        rule.cache().forgetTarget(TARGET)

        assertFalse(rule.removals.exists())
    }

    @Test
    fun `a wipe leaves no removal owed`() = runTest {
        val cache = forgottenWhileShut()
        assertTrue(rule.removals.exists())

        cache.wipe()

        assertFalse(rule.removals.exists())
    }

    @Test
    fun `a removal neither made nor written down while the database is shut deletes the file`() = runTest {
        forgottenWhileShut(removalsFile = unwritable())

        assertFalse(rule.storeFile.exists())
        assertNull(rule.cache().cached(CacheKey.target(TARGET)))
    }

    @Test
    fun `a removal neither made nor written down with the database open deletes the file`() = runTest {
        val removals = unwritable()
        val cache = rule.cache(openDatabase = ::databaseKeepingRows, removalsFile = { removals })
        cache.store(api.getMyTarget(TARGET), CacheKey.target(TARGET), cache.epoch())

        failure<CacheException.Unavailable> { cache.forgetTarget(TARGET) }

        assertFalse(rule.storeFile.exists())
        assertNull(rule.cache().cached(CacheKey.target(TARGET)))
    }

    @Test
    fun `a removal made though not written down keeps the rest of the cache`() = runTest {
        val removals = unwritable()
        val cache = rule.cache(removalsFile = { removals })
        cache.store(api.getMyTarget(OTHER), CacheKey.target(OTHER), cache.epoch())

        cache.forgetTarget(TARGET)

        assertNotNull(cache.cached(CacheKey.target(OTHER)))
    }

    /** A file under a file, which no write can make. */
    private fun unwritable(): File =
        File(File(rule.context.cacheDir, "not-a-folder").apply { writeText("file") }, Cache.REMOVALS_FILE)

    /** The database with its deletes refused, as a full disk refuses them. */
    private fun databaseKeepingRows(): StrideDatabase =
        StrideDatabase.build(rule.context, Cache.DATABASE_NAME).also { database ->
            database.openHelper.writableDatabase.execSQL(
                "CREATE TRIGGER keep_rows BEFORE DELETE ON cache_entry BEGIN SELECT RAISE(ABORT, 'full'); END"
            )
        }

    /** A cache whose file holds both targets, with [targets] forgotten while the file could not open and open since. */
    private suspend fun forgottenWhileShut(
        vararg targets: Int = intArrayOf(TARGET),
        removalsFile: File = rule.removals
    ): Cache {
        val before = rule.cache()
        before.store(api.getMyTarget(TARGET), CacheKey.target(TARGET), before.epoch())
        before.store(api.getMyTarget(OTHER), CacheKey.target(OTHER), before.epoch())
        var shut = true
        val cache = rule.cache(
            openDatabase = {
                if (shut) throw SQLiteCantOpenDatabaseException("unable to open database file")
                StrideDatabase.build(rule.context, Cache.DATABASE_NAME)
            },
            removalsFile = { removalsFile }
        )
        for (target in targets) failure<CacheException.Unavailable> { cache.forgetTarget(target) }
        shut = false
        return cache
    }

    private companion object {
        const val TARGET = 3
        const val OTHER = 7
    }
}
