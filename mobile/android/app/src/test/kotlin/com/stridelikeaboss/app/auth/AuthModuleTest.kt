package com.stridelikeaboss.app.auth

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.app.push.RecordingPushRegistration
import com.stridelikeaboss.core.auth.SignInStore
import com.stridelikeaboss.core.auth.TokenPair
import com.stridelikeaboss.core.auth.TokenStore
import com.stridelikeaboss.core.auth.TokenStoreException
import com.stridelikeaboss.core.data.Cache
import com.stridelikeaboss.core.data.CacheKey
import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import dagger.hilt.android.testing.HiltTestApplication
import java.util.concurrent.Executors
import javax.inject.Provider
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config

/**
 * The sign-in store the app's graph hands a sign-in. The app itself does not
 * run: it opens the token store as it starts, and DataStore refuses the second
 * one this test makes.
 */
@RunWith(AndroidJUnit4::class)
@Config(application = HiltTestApplication::class)
class AuthModuleTest {
    private val context: Context = ApplicationProvider.getApplicationContext()

    // Room refuses queries on the main thread, which the test runs on.
    private val executor = Executors.newSingleThreadExecutor()
    private val cache = Cache.create(context, executor.asCoroutineDispatcher())
    private val push = RecordingPushRegistration()

    // Robolectric gives each test a files folder of its own, so each has its own token store.
    private val store: SignInStore = AuthModule.signInStore(TokenStore.create(context), cache, Provider { push })

    @After
    fun stopExecutor() {
        executor.shutdownNow()
    }

    @Test
    fun `a sign-in through the app's store empties the cache first`() = runTest {
        val key = CacheKey.notificationSettings
        cache.store(FixtureStrideApi().getMyNotificationSettings(), key, cache.epoch())

        signIn()

        assertNull(cache.cached(key))
    }

    @Test
    fun `a sign-in through the app's store forgets the last session's push token`() = runTest {
        signIn()

        assertEquals("forget", push.calls.first())
    }

    @Test
    fun `the graph's sign-out clears the app's own token store`() = runTest {
        val tokens = TokenStore.create(context)

        // Robolectric has no Keystore, so an empty store is what the clear can be seen to reach.
        assertTrue(AuthModule.sessionClear(tokens, StandardTestDispatcher(testScheduler)).clear())
        assertNull(tokens.read())
    }

    private suspend fun signIn() {
        try {
            store.save(TokenPair(accessToken = "access", refreshToken = "refresh"))
        } catch (_: TokenStoreException) {
            // Robolectric has no Android Keystore, so the pair itself cannot be saved here.
        }
    }
}
