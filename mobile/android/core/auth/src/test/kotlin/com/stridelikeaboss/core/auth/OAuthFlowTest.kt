package com.stridelikeaboss.core.auth

import java.security.MessageDigest
import java.util.Base64
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class OAuthFlowTest {
    private val production = ServerConfig.parse("https://www.stridelikeaboss.com", debugBuild = false)
    private val device = DeviceDetails.of(name = "Pixel 7", deviceClass = DeviceClass.PHONE, model = "Pixel 7")
    private val events = mutableListOf<String>()
    private val pages = mutableListOf<AuthorizePage>()
    private val callbacks = SignInCallbacks(production)
    private val exchange = RecordingExchange(events)
    private val store = MemoryStore()

    private fun flow(
        server: ServerConfig = production,
        callbacks: SignInCallbacks = this.callbacks,
        keys: ApprovalKeyMaker = FakeKeyMaker(events),
        exchange: TokenExchange = this.exchange,
        store: SignInStore = this.store
    ) = OAuthFlow(server, callbacks, keys, exchange, store)

    /** Starts a sign-in and runs it up to its wait for the callback. */
    private fun TestScope.start(flow: OAuthFlow): Deferred<SignInResult> {
        val signIn = async {
            flow.signIn(device) { url ->
                events += "page"
                pages += AuthorizePage(url)
            }
        }
        runCurrent()
        return signIn
    }

    @Test
    fun `the same HTTPS redirect is sent at authorize and exchange`() = runTest {
        val signIn = start(flow())

        callbacks.receive(pages.single().allowed())

        assertEquals(SignInResult.SignedIn, signIn.await())
        assertEquals(HTTPS_REDIRECT, pages.single().redirect)
        assertEquals(HTTPS_REDIRECT, exchange.grants.single().redirectUri)
    }

    @Test
    fun `a local server gets the private scheme at authorize and exchange`() = runTest {
        val local = ServerConfig.parse("http://10.0.2.2:4000", debugBuild = true)
        val localCallbacks = SignInCallbacks(local)
        val signIn = start(flow(server = local, callbacks = localCallbacks))

        localCallbacks.receive(pages.single().allowed())

        assertEquals(SignInResult.SignedIn, signIn.await())
        assertEquals(SCHEME_REDIRECT, pages.single().redirect)
        assertEquals(SCHEME_REDIRECT, exchange.grants.single().redirectUri)
    }

    @Test
    fun `the key is made before the page opens and the exchange sends its public key with the device`() = runTest {
        val signIn = start(flow())

        assertEquals(listOf("key", "page"), events)
        callbacks.receive(pages.single().allowed(code = "abc"))
        signIn.await()

        val grant = exchange.grants.single()
        assertEquals(listOf("key", "page", "exchange"), events)
        assertEquals(FakeKeyMaker.PUBLIC_KEY, grant.approvalPublicKey)
        assertEquals("abc", grant.code)
        assertEquals(device, grant.device)
        assertEquals("Pixel 7", pages.single().deviceName)
        assertEquals(listOf(RecordingExchange.PAIR), store.saved)
    }

    @Test
    fun `the exchange sends the verifier the page's S256 challenge was made from`() = runTest {
        val signIn = start(flow())

        callbacks.receive(pages.single().allowed())
        signIn.await()

        val verifier = exchange.grants.single().codeVerifier
        val digest = MessageDigest.getInstance("SHA-256").digest(verifier.toByteArray(Charsets.US_ASCII))
        assertEquals(pages.single().challenge, Base64.getUrlEncoder().withoutPadding().encodeToString(digest))
    }

    @Test
    fun `each attempt has a new verifier and state`() = runTest {
        val flow = flow()
        val first = start(flow)
        callbacks.receive(pages[0].allowed())
        first.await()
        val second = start(flow)
        callbacks.receive(pages[1].allowed())
        second.await()

        assertNotEquals(pages[0].state, pages[1].state)
        assertNotEquals(exchange.grants[0].codeVerifier, exchange.grants[1].codeVerifier)
    }

    @Test
    fun `a device with no screen lock opens no page`() = runTest {
        val signIn = start(flow(keys = FakeKeyMaker(events, failure = SignInError.SCREEN_LOCK_NOT_SET)))

        assertEquals(SignInResult.Failed(SignInError.SCREEN_LOCK_NOT_SET), signIn.await())
        assertEquals(listOf("key"), events)
    }

    @Test
    fun `access_denied ends as cancelled and exchanges nothing`() = runTest {
        val signIn = start(flow())

        callbacks.receive(pages.single().denied())

        assertEquals(SignInResult.Failed(SignInError.CANCELLED), signIn.await())
        assertEquals(emptyList<AuthorizationGrant>(), exchange.grants)
    }

    @Test
    fun `a callback with another state is not the attempt's and leaves it waiting`() = runTest {
        val signIn = start(flow())
        val page = pages.single()

        val route = callbacks.receive("${page.redirect}?code=stolen&state=another")

        assertNotEquals(CallbackRoute.Answered, route)
        assertTrue("the sign-in still waits", signIn.isActive)
        assertEquals(emptyList<AuthorizationGrant>(), exchange.grants)
        callbacks.receive(page.allowed(code = "real"))
        assertEquals(SignInResult.SignedIn, signIn.await())
        assertEquals("real", exchange.grants.single().code)
    }

    @Test
    fun `a refused code fails the sign-in and is not sent again`() = runTest {
        val refusing = RecordingExchange(events, failure = SignInError.FAILED)
        val signIn = start(flow(exchange = refusing))

        callbacks.receive(pages.single().allowed())

        assertEquals(SignInResult.Failed(SignInError.FAILED), signIn.await())
        assertEquals(1, refusing.grants.size)
        assertEquals(emptyList<TokenPair>(), store.saved)
    }

    @Test
    fun `an exchange that cannot reach the server is a network error`() = runTest {
        val signIn = start(flow(exchange = RecordingExchange(events, failure = SignInError.NETWORK)))

        callbacks.receive(pages.single().allowed())

        assertEquals(SignInResult.Failed(SignInError.NETWORK), signIn.await())
    }

    @Test
    fun `a store that cannot save fails the sign-in`() = runTest {
        val signIn = start(flow(store = MemoryStore(refusesSave = true)))

        callbacks.receive(pages.single().allowed())

        assertEquals(SignInResult.Failed(SignInError.FAILED), signIn.await())
    }

    @Test
    fun `a closed browser ends the waiting sign-in as cancelled`() = runTest {
        val flow = flow()
        val signIn = start(flow)

        flow.browserClosed()

        assertEquals(SignInResult.Failed(SignInError.CANCELLED), signIn.await())
        assertNotEquals(CallbackRoute.Answered, callbacks.receive(pages.single().allowed()))
    }

    @Test
    fun `no browser fails the waiting sign-in`() = runTest {
        val flow = flow()
        val signIn = start(flow)

        flow.browserUnavailable()

        assertEquals(SignInResult.Failed(SignInError.FAILED), signIn.await())
    }

    @Test
    fun `a closed browser after the callback changes nothing`() = runTest {
        val flow = flow()
        val signIn = start(flow)

        callbacks.receive(pages.single().allowed())
        flow.browserClosed()

        assertEquals(SignInResult.SignedIn, signIn.await())
    }

    @Test
    fun `with no sign-in waiting a closed browser does nothing`() = runTest {
        val flow = flow()

        flow.browserClosed()
        flow.browserUnavailable()
        val signIn = start(flow)
        callbacks.receive(pages.single().allowed())

        assertEquals(SignInResult.SignedIn, signIn.await())
    }

    @Test
    fun `a cancelled sign-in stops waiting for its callback`() = runTest {
        val signIn = start(flow())

        signIn.cancelAndJoin()

        assertNotEquals(CallbackRoute.Answered, callbacks.receive(pages.single().allowed()))
        assertEquals(emptyList<AuthorizationGrant>(), exchange.grants)
    }

    private companion object {
        const val HTTPS_REDIRECT = "https://www.stridelikeaboss.com/oauth/callback"
        const val SCHEME_REDIRECT = "com.stridelikeaboss.app:/oauth/callback"
    }
}
