package com.stridelikeaboss.app.settings

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.app.MainActivity
import com.stridelikeaboss.app.auth.AuthModule
import com.stridelikeaboss.app.auth.StoredSignIn
import com.stridelikeaboss.app.push.PushModule
import com.stridelikeaboss.app.push.RecordingPushRegistration
import com.stridelikeaboss.core.auth.ServerConfig
import com.stridelikeaboss.core.auth.SessionClear
import com.stridelikeaboss.core.auth.SessionTokens
import com.stridelikeaboss.core.auth.SessionWriter
import com.stridelikeaboss.core.auth.SignInCallbacks
import com.stridelikeaboss.core.auth.SignInStore
import com.stridelikeaboss.core.auth.TokenPair
import com.stridelikeaboss.core.data.Cache
import com.stridelikeaboss.core.data.CacheKey
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import com.stridelikeaboss.core.push.NotificationAccess
import com.stridelikeaboss.core.push.NotifyAnswer
import com.stridelikeaboss.core.push.PushRegistration
import com.stridelikeaboss.core.push.PushStore
import com.stridelikeaboss.core.push.SystemNotificationAccess
import dagger.Module
import dagger.Provides
import dagger.hilt.InstallIn
import dagger.hilt.android.qualifiers.ApplicationContext
import dagger.hilt.android.testing.HiltAndroidRule
import dagger.hilt.android.testing.HiltAndroidTest
import dagger.hilt.android.testing.HiltTestApplication
import dagger.hilt.android.testing.UninstallModules
import dagger.hilt.components.SingletonComponent
import java.util.Collections
import javax.inject.Inject
import javax.inject.Singleton
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.test.runTest
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.RecordedRequest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowNetworkCapabilities

/**
 * Sign out of this device through the app's real graph and its one client:
 * what reaches the server and the push registration, in which order, and that
 * the cache is empty when Sign in shows. Only the token store and Firebase
 * are fakes, which Robolectric has no Keystore and no Play services for.
 */
@HiltAndroidTest
@UninstallModules(AuthModule::class, PushModule::class)
@RunWith(AndroidJUnit4::class)
@Config(application = HiltTestApplication::class, qualifiers = "w411dp-h914dp-xxhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class SignOutGraphTest {
    @get:Rule(order = 0)
    val hilt = HiltAndroidRule(this)

    @get:Rule(order = 1)
    val compose = createEmptyComposeRule()

    @Inject
    lateinit var cache: Cache

    @Inject
    lateinit var store: PushStore

    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val starts = context.getString(DesignR.string.settings_quiet_starts)
    private val signOut = context.getString(DesignR.string.settings_sign_out)
    private val confirm = context.getString(DesignR.string.settings_sign_out_confirm)
    private val signIn = context.getString(DesignR.string.sign_in_action)
    private val avatar = hasContentDescription(context.getString(DesignR.string.shell_settings))

    @Before
    fun start() {
        steps.clear()
        signedIn.value = true
        revoked = NO_CONTENT
        server = MockWebServer()
        server.dispatcher = Fixtures
        server.start()
        hilt.inject()
    }

    @After
    fun stop() {
        server.close()
    }

    @Test
    fun `signing out unregisters, revokes, forgets the Firebase token and then clears the session`() = runTest {
        network(internet = true)

        signOutOfThisDevice()

        assertEquals(listOf("unregister", REVOKE, "forget", "clear"), steps.toList())
    }

    @Test
    fun `a revoke the server refuses stops nothing on the device`() = runTest {
        network(internet = true)
        revoked = SERVER_ERROR

        signOutOfThisDevice()

        assertEquals(listOf("unregister", REVOKE, "forget", "clear"), steps.toList())
    }

    @Test
    fun `an offline sign-out asks the server nothing and still clears the device`() = runTest {
        network(internet = false)

        signOutOfThisDevice()

        assertEquals(listOf("forget", "clear"), steps.toList())
    }

    @Test
    fun `signing out leaves no settings in the cache`() = runTest {
        network(internet = true)
        val key = CacheKey.notificationSettings
        cache.store(FixtureStrideApi().getMyNotificationSettings(), key, cache.epoch())
        assertNotNull(cache.cached(key))

        signOutOfThisDevice()

        assertNull(cache.cached(key))
    }

    /** Opens Settings signed in, past the notifications prompt, confirms the sign-out and waits for Sign in. */
    private suspend fun signOutOfThisDevice() {
        store.record(NotifyAnswer.NOT_NOW)
        ActivityScenario.launch(MainActivity::class.java).use {
            compose.waitUntilExactlyOneExists(avatar, WAIT_MILLIS)
            compose.onNode(avatar).performClick()
            // The person and the settings come above Sign out and move it down, so a tap before then can miss it.
            compose.waitUntilExactlyOneExists(hasText(PERSON), WAIT_MILLIS)
            compose.waitUntilExactlyOneExists(hasText(starts), WAIT_MILLIS)
            compose.onNode(hasText(signOut)).performScrollTo().performClick()
            val button = hasText(confirm) and hasClickAction() and hasAnyAncestor(isDialog())
            compose.waitUntilExactlyOneExists(button, WAIT_MILLIS)
            // The shell looks at the push token as it opens, which is no step of the sign-out.
            steps.clear()
            compose.onNode(button).performClick()
            compose.waitUntilExactlyOneExists(hasText(signIn), WAIT_MILLIS)
        }
    }

    private fun network(internet: Boolean) {
        val manager = context.getSystemService(ConnectivityManager::class.java)
        val capabilities = ShadowNetworkCapabilities.newInstance()
        if (internet) shadowOf(capabilities).addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        shadowOf(manager).setNetworkCapabilities(manager.activeNetwork, capabilities)
    }

    /** Answers the person and their settings from the shared fixtures, notes the revoke and has nothing else. */
    private object Fixtures : Dispatcher() {
        override fun dispatch(request: RecordedRequest): MockResponse = when (request.url.encodedPath) {
            "/api/me" -> fixture("getMe")

            "/api/me/notification_settings" -> fixture("getMyNotificationSettings")

            "/api/me/devices/current" -> {
                steps += "${request.method} ${request.url.encodedPath}"
                MockResponse.Builder().code(revoked).build()
            }

            else -> MockResponse.Builder().code(NOT_FOUND).body("{}").build()
        }

        private fun fixture(operationId: String): MockResponse {
            val body = checkNotNull(FixtureStrideApi::class.java.getResource("/$operationId.json")).readText()
            return MockResponse.Builder().code(OK).setHeader("Content-Type", "application/json").body(body).build()
        }
    }

    @Module
    @InstallIn(SingletonComponent::class)
    internal object FakeAuthModule {
        @Provides
        @Singleton
        fun serverConfig(): ServerConfig = ServerConfig.parse("http://127.0.0.1:${server.port}", true)

        @Provides
        @Singleton
        fun signInCallbacks(server: ServerConfig): SignInCallbacks = SignInCallbacks(server)

        @Provides
        @Singleton
        fun sessionTokens(): SessionTokens = FixedPair()

        @Provides
        @Singleton
        fun signInStore(): SignInStore = FakeSignInStore

        @Provides
        @StoredSignIn
        fun storedSignIn(): Flow<Boolean> = signedIn

        @Provides
        fun sessionClear(): SessionClear = SessionClear {
            steps += "clear"
            signedIn.value = false
            true
        }
    }

    @Module
    @InstallIn(SingletonComponent::class)
    internal object FakePushModule {
        @Provides
        @Singleton
        fun pushStore(@ApplicationContext context: Context): PushStore = PushStore.create(context)

        @Provides
        fun notificationAccess(@ApplicationContext context: Context): NotificationAccess =
            SystemNotificationAccess(context)

        @Provides
        @Singleton
        fun pushRegistration(): PushRegistration = RecordingPushRegistration(steps)
    }

    private object FakeSignInStore : SignInStore {
        override val signedIn: Flow<Boolean> = SignOutGraphTest.signedIn

        override suspend fun save(pair: TokenPair) = Unit
    }

    /** One signed-in device whose pair never changes. */
    @OptIn(SessionWriter::class)
    private class FixedPair : SessionTokens {
        override suspend fun read(): TokenPair = TokenPair(accessToken = "access", refreshToken = "refresh")

        override suspend fun rotate(previous: TokenPair, next: TokenPair): Boolean = false

        override suspend fun clear() = Unit
    }

    private companion object {
        const val WAIT_MILLIS = 5_000L

        /** The fixtures' person. */
        const val PERSON = "Alex Example"
        const val OK = 200
        const val NO_CONTENT = 204
        const val NOT_FOUND = 404
        const val SERVER_ERROR = 500
        const val REVOKE = "DELETE /api/me/devices/current"

        val signedIn = MutableStateFlow(true)

        // The sign-out's steps, the server's and the device's, in the order they came.
        val steps: MutableList<String> = Collections.synchronizedList(mutableListOf())

        @Volatile
        var revoked = NO_CONTENT

        // A new server for each test: a closed MockWebServer cannot start again.
        lateinit var server: MockWebServer
    }
}
