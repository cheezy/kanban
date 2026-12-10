package com.stridelikeaboss.core.data

import android.database.sqlite.SQLiteCantOpenDatabaseException
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.auth.SignInStore
import com.stridelikeaboss.core.auth.TokenPair
import com.stridelikeaboss.core.auth.TokenStoreException
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** The wipes a session causes: a refused sign-in, each new sign-in, and a read of signed out. */
@RunWith(AndroidJUnit4::class)
class CacheSessionTest {
    @get:Rule
    internal val rule = CacheRule()

    private val pair = TokenPair(accessToken = "access", refreshToken = "refresh")

    @Test
    fun `a refused sign-in wipes the cache`() = runTest {
        val cache = rule.cache()
        cache.store("review", reviewText(REVIEW), cache.epoch())

        CacheCleanup(cache).clearForSignOut()

        assertNull(cache.cached(reviewText(REVIEW)))
    }

    @Test
    fun `a sign-in empties the cache saves the pair and refuses stores that set out before it`() = runTest {
        val cache = rule.cache()
        val store = MemoryStore()
        val before = cache.epoch()
        cache.store("someone else's review", reviewText(REVIEW), before)

        CacheWipingSignInStore(store, cache).save(pair)

        assertNull(cache.cached(reviewText(REVIEW)))
        assertEquals(listOf(pair), store.saved)
        failure<CacheException.Superseded> { cache.store("late", reviewText(REVIEW), before) }
    }

    @Test
    fun `a sign-in whose wipe fails is not saved`() = runTest {
        val cache = rule.cache(
            deleteStore = {},
            openDatabase = { throw SQLiteCantOpenDatabaseException("unable to open database file") }
        )
        rule.storeFile.parentFile?.mkdirs()
        rule.storeFile.writeText("kept")
        val store = MemoryStore()

        failure<TokenStoreException> { CacheWipingSignInStore(store, cache).save(pair) }

        assertTrue(store.saved.isEmpty())
    }

    @Test
    fun `says signed in as the token store does`() = runTest {
        val store = MemoryStore()
        store.signedInNow.value = true

        assertTrue(CacheWipingSignInStore(store, rule.cache()).signedIn.first())
    }

    @Test
    fun `reading signed out wipes the cache`() = runTest {
        val cache = rule.cache()
        cache.store("someone's review", reviewText(REVIEW), cache.epoch())

        assertFalse(CacheWipingSignInStore(MemoryStore(), cache).signedIn.first())

        assertNull(cache.cached(reviewText(REVIEW)))
    }

    @Test
    fun `reading signed in keeps the cache`() = runTest {
        val cache = rule.cache()
        cache.store("my review", reviewText(REVIEW), cache.epoch())
        val store = MemoryStore()
        store.signedInNow.value = true

        assertTrue(CacheWipingSignInStore(store, cache).signedIn.first())

        assertEquals("my review", cache.cached(reviewText(REVIEW))?.value)
    }

    @Test
    fun `reading signed out says so when the wipe fails`() = runTest {
        val cache = rule.cache(
            deleteStore = {},
            openDatabase = { throw SQLiteCantOpenDatabaseException("unable to open database file") }
        )
        rule.storeFile.parentFile?.mkdirs()
        rule.storeFile.writeText("kept")

        assertFalse(succeeds { CacheWipingSignInStore(MemoryStore(), cache).signedIn.first() })
    }

    private class MemoryStore : SignInStore {
        val saved = mutableListOf<TokenPair>()
        val signedInNow = MutableStateFlow(false)

        override val signedIn: Flow<Boolean> = signedInNow

        override suspend fun save(pair: TokenPair) {
            saved += pair
        }
    }

    private companion object {
        const val REVIEW = 4812
    }
}
