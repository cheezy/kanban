package com.stridelikeaboss.app.auth

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.auth.TokenPair
import com.stridelikeaboss.core.auth.TokenStore
import com.stridelikeaboss.core.auth.TokenStoreException
import com.stridelikeaboss.core.data.Cache
import com.stridelikeaboss.core.data.CacheKey
import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import java.util.concurrent.Executors
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith

/** The sign-in store the app's graph hands a sign-in. */
@RunWith(AndroidJUnit4::class)
class AuthModuleTest {
    private val context: Context = ApplicationProvider.getApplicationContext()

    // Room refuses queries on the main thread, which the test runs on.
    private val executor = Executors.newSingleThreadExecutor()

    @After
    fun stopExecutor() {
        executor.shutdownNow()
    }

    @Test
    fun `a sign-in through the app's store empties the cache first`() = runTest {
        val cache = Cache.create(context, executor.asCoroutineDispatcher())
        val key = CacheKey.notificationSettings
        cache.store(FixtureStrideApi().getMyNotificationSettings(), key, cache.epoch())
        val store = AuthModule.signInStore(TokenStore.create(context), cache)

        try {
            store.save(TokenPair(accessToken = "access", refreshToken = "refresh"))
        } catch (_: TokenStoreException) {
            // Robolectric has no Android Keystore, so the pair itself cannot be saved here.
        }

        assertNull(cache.cached(key))
    }
}
