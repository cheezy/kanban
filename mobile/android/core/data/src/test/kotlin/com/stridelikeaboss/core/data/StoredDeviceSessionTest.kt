package com.stridelikeaboss.core.data

import android.database.sqlite.SQLiteCantOpenDatabaseException
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class StoredDeviceSessionTest {
    @get:Rule
    internal val rule = CacheRule()

    private val calls = mutableListOf<String>()

    @Test
    fun `a wipe empties the cache`() = runTest {
        val cache = rule.cache()
        cache.store("kept", textKey(CacheKind.Task, "1"), cache.epoch(), CacheRule.NOW)

        StoredDeviceSession(FixtureStrideApi(), cache) { true }.wipe()

        assertNull(cache.cached(textKey(CacheKind.Task, "1")))
    }

    @Test
    fun `a cache that can neither be deleted nor opened stops no sign-out and owes the scrub`() = runTest {
        var opens = 0
        val cache = rule.cache(
            deleteStore = {},
            openDatabase = {
                opens++
                if (opens > 1) throw SQLiteCantOpenDatabaseException("unable to open database file")
                StrideDatabase.build(rule.context, Cache.DATABASE_NAME)
            }
        )
        cache.store("kept", textKey(CacheKind.Task, "1"), cache.epoch(), CacheRule.NOW)

        succeeds { StoredDeviceSession(FixtureStrideApi(), cache) { true }.wipe() }

        assertTrue(rule.marker.exists())
    }

    @Test
    fun `a revoke with no network stops no sign-out`() = runTest {
        val api = FixtureStrideApi(unreachable = setOf(REVOKE), onCall = { calls += it })

        succeeds { StoredDeviceSession(api, rule.cache()) { true }.revoke() }

        assertEquals(listOf(REVOKE), calls)
    }

    @Test
    fun `a clear says the tokens are gone`() = runTest {
        assertTrue(StoredDeviceSession(FixtureStrideApi(), rule.cache()) { true }.clear())
    }

    @Test
    fun `a clear that failed says so`() = runTest {
        assertFalse(StoredDeviceSession(FixtureStrideApi(), rule.cache()) { false }.clear())
    }

    private companion object {
        const val REVOKE = "signOutCurrentDevice"
    }
}
