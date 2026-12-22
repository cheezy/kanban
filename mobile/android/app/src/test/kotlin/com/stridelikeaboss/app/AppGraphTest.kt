package com.stridelikeaboss.app

import android.content.Context
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.app.auth.AuthModule
import com.stridelikeaboss.app.auth.StoredSignIn
import com.stridelikeaboss.app.network.IoDispatcher
import com.stridelikeaboss.app.network.NetworkModule
import com.stridelikeaboss.app.widget.DecisionsWidgetEntryPoint
import com.stridelikeaboss.core.auth.ServerConfig
import com.stridelikeaboss.core.auth.SessionClear
import com.stridelikeaboss.core.auth.SessionTokens
import com.stridelikeaboss.core.auth.SessionWriter
import com.stridelikeaboss.core.auth.SignInCallbacks
import com.stridelikeaboss.core.auth.SignInStore
import com.stridelikeaboss.core.auth.TokenPair
import com.stridelikeaboss.core.data.Cache
import com.stridelikeaboss.core.data.CacheCleanup
import com.stridelikeaboss.core.data.CacheKey
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.network.AppUpdateState
import com.stridelikeaboss.core.network.SessionCleanup
import com.stridelikeaboss.core.network.SessionException
import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import com.stridelikeaboss.core.network.live.LiveChannel
import com.stridelikeaboss.core.network.live.LiveLifecycle
import com.stridelikeaboss.core.push.PushCleanup
import com.stridelikeaboss.core.push.PushRegistration
import com.stridelikeaboss.core.push.WidgetRefresher
import dagger.Module
import dagger.Provides
import dagger.hilt.InstallIn
import dagger.hilt.android.EntryPointAccessors
import dagger.hilt.android.testing.HiltAndroidRule
import dagger.hilt.android.testing.HiltAndroidTest
import dagger.hilt.android.testing.HiltTestApplication
import dagger.hilt.android.testing.UninstallModules
import dagger.hilt.components.SingletonComponent
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import javax.inject.Inject
import javax.inject.Provider
import javax.inject.Singleton
import kotlin.coroutines.EmptyCoroutineContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * The app's real Hilt graph, with only AuthModule's bindings replaced (the
 * server, a fixed signed-in pair for the refresh and a sign-in store that
 * reads signed out): a 426 the injected client receives switches the
 * running app to Update required, so the client and the app root share one
 * update state; a refused refresh wipes the injected cache and forgets the
 * push token of the graph's one registration; the cache runs
 * while every one of the client's threads is busy; the client's
 * dispatcher is a limited view beside Dispatchers.IO; the live
 * lifecycle the shell drives is the graph's one live channel; and one widget
 * refresher serves every asker.
 */
@HiltAndroidTest
@UninstallModules(AuthModule::class)
@RunWith(AndroidJUnit4::class)
@Config(application = HiltTestApplication::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class AppGraphTest {
    @get:Rule(order = 0)
    val hilt = HiltAndroidRule(this)

    @get:Rule(order = 1)
    val compose = createEmptyComposeRule()

    @Inject
    lateinit var api: StrideApi

    @Inject
    lateinit var update: AppUpdateState

    @Inject
    @field:IoDispatcher
    lateinit var io: CoroutineDispatcher

    @Inject
    lateinit var cache: Cache

    @Inject
    lateinit var live: LiveChannel

    @Inject
    lateinit var liveLifecycle: LiveLifecycle

    @Inject
    lateinit var push: Provider<PushRegistration>

    @Inject
    lateinit var widgets: WidgetRefresher

    @Inject
    lateinit var cleanups: Set<@JvmSuppressWildcards SessionCleanup>

    private val context = ApplicationProvider.getApplicationContext<Context>()

    @Before
    fun start() {
        server = MockWebServer()
        server.start()
        hilt.inject()
    }

    @After
    fun stop() {
        server.close()
    }

    @Test
    fun `the live lifecycle the graph gives is its one live channel`() {
        assertSame(live, liveLifecycle)
    }

    @Test
    fun `the graph has one push registration`() {
        assertSame(push.get(), push.get())
    }

    @Test
    fun `a push, Now and the widget's own work share one widget refresher`() {
        val widget = EntryPointAccessors.fromApplication(context, DecisionsWidgetEntryPoint::class.java)

        assertSame(widgets, widget.refresher())
    }

    @Test
    fun `a refused refresh forgets the push token as well as the cache`() {
        assertEquals(
            setOf(CacheCleanup::class, PushCleanup::class),
            cleanups.map { cleanup -> cleanup::class }.toSet()
        )
    }

    @Test
    fun `a 426 the client receives shows Update required`() = runTest {
        server.enqueue(MockResponse.Builder().code(UPGRADE_REQUIRED).body(REFUSED).build())
        val title = context.getString(DesignR.string.update_required_title)

        ActivityScenario.launch(MainActivity::class.java).use {
            compose.onNodeWithText(context.getString(R.string.app_name)).assertIsDisplayed()

            val refused = try {
                api.getMe()
                null
            } catch (e: CancellationException) {
                throw e
            } catch (e: RuntimeException) { // the generated client's ClientException stays inside core:network
                e
            }

            compose.waitUntil(WAIT_MILLIS) { compose.onAllNodesWithText(title).fetchSemanticsNodes().isNotEmpty() }
            compose.onNodeWithText(title).assertIsDisplayed()
            assertNotNull("the 426 reached the caller as an error", refused)
            assertEquals("the Play page the server named", STORE_URL, update.required.value?.storeLink)
            val request = server.takeRequest()
            assertEquals("Bearer $ACCESS", request.headers["Authorization"])
            assertEquals(
                "android/${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})",
                request.headers["X-Stride-App"]
            )
        }
    }

    @Test
    fun `a refused refresh wipes the cache`() = runTest {
        val key = CacheKey.notificationSettings
        cache.store(FixtureStrideApi().getMyNotificationSettings(), key, cache.epoch())
        server.enqueue(MockResponse.Builder().code(UNAUTHORIZED).build())
        server.enqueue(MockResponse.Builder().code(BAD_REQUEST).body(INVALID_GRANT).build())

        val refused = try {
            api.getMe()
            null
        } catch (e: SessionException.SignedOut) {
            e
        }

        assertNotNull("the refused sign-in reached the caller as signed out", refused)
        assertNull(cache.cached(key))
    }

    @Test
    fun `the cache runs while every client thread is busy`() = runTest {
        val release = CountDownLatch(1)
        val busy = CountDownLatch(NetworkModule.CLIENT_THREADS)
        try {
            repeat(NetworkModule.CLIENT_THREADS) {
                io.dispatch(
                    EmptyCoroutineContext,
                    Runnable {
                        busy.countDown()
                        release.await()
                    }
                )
            }
            assertTrue("every client thread is busy", busy.await(WAIT_MILLIS, TimeUnit.MILLISECONDS))

            // A wipe queued behind busy threads cannot finish its cancellation until they free up, so it runs apart.
            // lesson-ok: off the test's thread, so a wipe stuck behind the client's threads never holds the test
            val wipe = async(Dispatchers.Default) { cache.wipe() }
            // lesson-ok: a wall-clock limit; runTest's own clock skips ahead while the wipe waits on a thread
            val finished = withContext(Dispatchers.Default.limitedParallelism(1)) {
                withTimeoutOrNull(WAIT_MILLIS) { wipe.await() }
            }

            assertNotNull("the wipe finished while every client thread was busy", finished)
        } finally {
            release.countDown()
        }
    }

    @Test
    fun `the client's dispatcher is a limited view beside Dispatchers IO`() {
        val release = CountDownLatch(1)
        val busy = CountDownLatch(NetworkModule.CLIENT_THREADS)
        try {
            repeat(NetworkModule.CLIENT_THREADS) {
                io.dispatch(
                    EmptyCoroutineContext,
                    Runnable {
                        busy.countDown()
                        release.await()
                    }
                )
            }
            assertTrue("every client thread is busy", busy.await(WAIT_MILLIS, TimeUnit.MILLISECONDS))

            val ran = CountDownLatch(1)
            // lesson-ok: TokenStore's DataStore runs on Dispatchers.IO itself, beside the client's view of it
            Dispatchers.IO.dispatch(EmptyCoroutineContext, Runnable { ran.countDown() })
            assertTrue("Dispatchers.IO still ran a task", ran.await(WAIT_MILLIS, TimeUnit.MILLISECONDS))
        } finally {
            release.countDown()
        }
    }

    @Module
    @InstallIn(SingletonComponent::class)
    internal object TestAuthModule {
        @Provides
        @Singleton
        fun serverConfig(): ServerConfig = ServerConfig.parse("http://127.0.0.1:${server.port}", true)

        @Provides
        @Singleton
        fun signInCallbacks(server: ServerConfig): SignInCallbacks = SignInCallbacks(server)

        @Provides
        @Singleton
        fun sessionTokens(): SessionTokens = SignedIn()

        // Signed out to the app's root, so the root asks the server nothing itself
        // and the test's own request takes the one answer queued.
        @Provides
        @Singleton
        fun signInStore(): SignInStore = NeverSignedIn

        @Provides
        @StoredSignIn
        fun storedSignIn(): Flow<Boolean> = NeverSignedIn.signedIn

        @Provides
        fun sessionClear(): SessionClear = SessionClear { true }
    }

    private object NeverSignedIn : SignInStore {
        override val signedIn: Flow<Boolean> = flowOf(false)

        override suspend fun save(pair: TokenPair) = Unit
    }

    /** One signed-in device whose pair never changes. */
    @OptIn(SessionWriter::class)
    private class SignedIn : SessionTokens {
        override suspend fun read(): TokenPair = TokenPair(accessToken = ACCESS, refreshToken = "refresh")

        override suspend fun rotate(previous: TokenPair, next: TokenPair): Boolean = false

        override suspend fun clear() = Unit
    }

    private companion object {
        const val UPGRADE_REQUIRED = 426
        const val UNAUTHORIZED = 401
        const val BAD_REQUEST = 400
        const val INVALID_GRANT = """{"error":"invalid_grant"}"""
        const val ACCESS = "access"
        const val WAIT_MILLIS = 5_000L
        const val STORE_URL = "https://play.google.com/store/apps/details?id=com.stridelikeaboss.app&hl=de"
        const val REFUSED = """{"error":"app_update_required","store_url":"$STORE_URL"}"""

        // A new server for each test: a closed MockWebServer cannot start again, and the
        // graph reads the port when it is built, after start().
        lateinit var server: MockWebServer
    }
}
