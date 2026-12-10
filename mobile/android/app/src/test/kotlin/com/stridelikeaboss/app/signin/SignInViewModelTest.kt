package com.stridelikeaboss.app.signin

import androidx.lifecycle.SavedStateHandle
import app.cash.turbine.test
import com.stridelikeaboss.app.signin.SignInPhase.Access
import com.stridelikeaboss.core.auth.ApprovalKeyMaker
import com.stridelikeaboss.core.auth.ApprovalUnlock
import com.stridelikeaboss.core.auth.AuthorizationGrant
import com.stridelikeaboss.core.auth.AuthorizeBrowser
import com.stridelikeaboss.core.auth.CallbackRoute
import com.stridelikeaboss.core.auth.DeviceClass
import com.stridelikeaboss.core.auth.DeviceDetails
import com.stridelikeaboss.core.auth.OAuthFlow
import com.stridelikeaboss.core.auth.ServerConfig
import com.stridelikeaboss.core.auth.SignInCallbacks
import com.stridelikeaboss.core.auth.SignInError
import com.stridelikeaboss.core.auth.TokenExchange
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.network.AppAccess
import com.stridelikeaboss.core.network.AppAccessSource
import java.util.Optional
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class SignInViewModelTest {
    // One scheduler for Main and the test body, so runTest drives the view model's scope.
    private val main = StandardTestDispatcher()
    private val server = ServerConfig.parse("https://www.stridelikeaboss.com", debugBuild = false)
    private val callbacks = SignInCallbacks(server)
    private val security = FakeSecurity()
    private val browser = AuthorizeBrowser { _, _ -> true }

    @Before
    fun setMain() {
        Dispatchers.setMain(main)
    }

    @After
    fun resetMain() {
        Dispatchers.resetMain()
    }

    private fun services(
        keys: ApprovalKeyMaker = FakeKeys(),
        exchange: TokenExchange = FakeExchange(),
        store: FakeStore = FakeStore(),
        access: AppAccessSource = FakeAccess()
    ) = SignInServices(
        flow = OAuthFlow(server, callbacks, keys, exchange, store),
        access = access,
        signedIn = store.signedIn,
        security = security,
        browser = browser,
        web = StrideWeb(server),
        device = { DeviceDetails.of(name = "Pixel 7", deviceClass = DeviceClass.PHONE) }
    )

    private val SignInViewModel.phase: SignInPhase get() = uiState.value.phase

    /** Brings the app to the front and lets the token store answer. */
    private fun TestScope.start(viewModel: SignInViewModel) {
        viewModel.onForeground()
        runCurrent()
    }

    /** Presses Sign in, and gives the authorize page the activity was asked to open and a browser took. */
    private suspend fun pressSignIn(viewModel: SignInViewModel): AuthorizeUrl {
        viewModel.onSignIn()
        val effect = viewModel.effects.first() as SignInEffect.OpenAuthorizePage
        viewModel.onAuthorizePage(opened = true)
        return AuthorizeUrl(effect.url)
    }

    @Test
    fun `a completed flow stores tokens and loads me`() = runTest(main) {
        val store = FakeStore()
        val access = FakeAccess(AppAccess.UNLOCKED)
        val viewModel = SignInViewModel(services(store = store, access = access))

        viewModel.uiState.test {
            assertEquals(SignInPhase.Starting, awaitItem().phase)
            start(viewModel)
            assertEquals(SignInPhase.SignedOut(), awaitItem().phase)
            val page = pressSignIn(viewModel)
            assertEquals(SignInPhase.SigningIn, awaitItem().phase)
            callbacks.receive(page.allowed())
            assertEquals(SignInPhase.SignedIn(Access.CHECKING), awaitItem().phase)
            assertEquals(SignInPhase.SignedIn(Access.UNLOCKED), awaitItem().phase)
            runCurrent()
            expectNoEvents()
        }
        assertEquals(listOf(FakeExchange.PAIR), store.saved)
        assertEquals(1, access.asks)
        assertFalse("the app takes the screen's place", viewModel.uiState.value.showsScreen)
    }

    @Test
    fun `the approval key is made before the tab opens and its public key is sent`() = runTest(main) {
        val gate = CompletableDeferred<Unit>()
        val exchange = FakeExchange()
        val viewModel = SignInViewModel(services(keys = FakeKeys(gate = gate), exchange = exchange))
        start(viewModel)

        viewModel.effects.test {
            viewModel.onSignIn()
            runCurrent()
            expectNoEvents()

            gate.complete(Unit)
            val page = AuthorizeUrl((awaitItem() as SignInEffect.OpenAuthorizePage).url)
            callbacks.receive(page.allowed())
            runCurrent()
        }

        assertEquals(FakeKeys.PUBLIC_KEY, exchange.grants.single().approvalPublicKey)
    }

    @Test
    fun `no screen lock shows the message and does not open the tab`() = runTest(main) {
        val viewModel = SignInViewModel(services(keys = FakeKeys(failure = SignInError.SCREEN_LOCK_NOT_SET)))
        start(viewModel)

        viewModel.effects.test {
            viewModel.onSignIn()
            runCurrent()
            expectNoEvents()
        }

        assertEquals(SignInPhase.SignedOut(SignInError.SCREEN_LOCK_NOT_SET), viewModel.phase)
        assertEquals(DesignR.string.sign_in_screen_lock_required, viewModel.uiState.value.problem)
    }

    @Test
    fun `Android 9 or 10 with no biometric shows the message and does not open the tab`() = runTest(main) {
        val viewModel = SignInViewModel(services(keys = FakeKeys(failure = SignInError.BIOMETRIC_NOT_SET)))
        start(viewModel)

        viewModel.effects.test {
            viewModel.onSignIn()
            runCurrent()
            expectNoEvents()
        }

        assertEquals(SignInPhase.SignedOut(SignInError.BIOMETRIC_NOT_SET), viewModel.phase)
        assertEquals(DesignR.string.sign_in_biometric_required, viewModel.uiState.value.problem)
    }

    @Test
    fun `cancel and access_denied return to the screen with no error`() = runTest(main) {
        val exchange = FakeExchange()
        val viewModel = SignInViewModel(services(exchange = exchange))
        start(viewModel)

        pressSignIn(viewModel)
        viewModel.onBackground()
        viewModel.onForeground()
        runCurrent()
        val afterClosingTheBrowser = viewModel.uiState.value

        val page = pressSignIn(viewModel)
        callbacks.receive(page.denied())
        runCurrent()
        val afterPressingCancel = viewModel.uiState.value

        assertEquals(SignInPhase.SignedOut(), afterClosingTheBrowser.phase)
        assertNull(afterClosingTheBrowser.problem)
        assertEquals(SignInPhase.SignedOut(), afterPressingCancel.phase)
        assertNull(afterPressingCancel.problem)
        assertEquals(emptyList<AuthorizationGrant>(), exchange.grants)
    }

    @Test
    fun `a network error shows the retry message`() = runTest(main) {
        val viewModel = SignInViewModel(services(exchange = FakeExchange(failure = SignInError.NETWORK)))
        start(viewModel)

        callbacks.receive(pressSignIn(viewModel).allowed())
        runCurrent()

        assertEquals(SignInPhase.SignedOut(SignInError.NETWORK), viewModel.phase)
        assertEquals(DesignR.string.sign_in_network_error, viewModel.uiState.value.problem)
    }

    @Test
    fun `a person without the Organization plan sees the locked panel, asked again on foreground`() = runTest(main) {
        val access = FakeAccess(AppAccess.LOCKED)
        val viewModel = SignInViewModel(services(access = access))
        start(viewModel)

        viewModel.uiState.test {
            assertEquals(SignInPhase.SignedOut(), awaitItem().phase)
            callbacks.receive(pressSignIn(viewModel).allowed())
            assertEquals(SignInPhase.SigningIn, awaitItem().phase)
            assertEquals(SignInPhase.SignedIn(Access.CHECKING), awaitItem().phase)
            val locked = awaitItem()
            assertEquals(SignInPhase.Locked, locked.phase)
            assertTrue("the panel shows on the Sign in screen", locked.showsScreen && locked.isLocked)

            start(viewModel)
            assertEquals(2, access.asks)
            expectNoEvents()

            access.answer = AppAccess.UNLOCKED
            start(viewModel)
            assertEquals(SignInPhase.SignedIn(Access.UNLOCKED), awaitItem().phase)
            assertEquals(3, access.asks)
        }
    }

    @Test
    fun `me unreachable keeps the app signed in`() = runTest(main) {
        val store = FakeStore()
        val access = FakeAccess(AppAccess.UNKNOWN)
        val viewModel = SignInViewModel(services(store = store, access = access))
        start(viewModel)

        callbacks.receive(pressSignIn(viewModel).allowed())
        runCurrent()

        assertEquals(SignInPhase.SignedIn(Access.UNKNOWN), viewModel.phase)
        assertFalse("the app shows, not Sign in", viewModel.uiState.value.showsScreen)
        assertEquals(listOf(FakeExchange.PAIR), store.saved)
    }

    @Test
    fun `the state parameter must match`() = runTest(main) {
        val exchange = FakeExchange()
        val viewModel = SignInViewModel(services(exchange = exchange))
        start(viewModel)
        val page = pressSignIn(viewModel)

        val route = callbacks.receive(page.forged())
        runCurrent()

        assertNotEquals(CallbackRoute.Answered, route)
        assertEquals(SignInPhase.SigningIn, viewModel.phase)
        assertEquals(emptyList<AuthorizationGrant>(), exchange.grants)
    }

    @Test
    fun `a refused exchange shows that the sign-in did not finish`() = runTest(main) {
        val viewModel = SignInViewModel(services(exchange = FakeExchange(failure = SignInError.FAILED)))
        start(viewModel)

        callbacks.receive(pressSignIn(viewModel).allowed())
        runCurrent()

        assertEquals(SignInPhase.SignedOut(SignInError.FAILED), viewModel.phase)
        assertEquals(DesignR.string.sign_in_failed, viewModel.uiState.value.problem)
    }

    @Test
    fun `a device with no browser shows that the sign-in did not finish`() = runTest(main) {
        val viewModel = SignInViewModel(services())
        start(viewModel)

        viewModel.onSignIn()
        viewModel.effects.first()
        viewModel.onAuthorizePage(opened = false)
        runCurrent()

        assertEquals(SignInPhase.SignedOut(SignInError.FAILED), viewModel.phase)
    }

    @Test
    fun `an authorize page nothing can be asked to open fails the sign-in`() = runTest(main) {
        val viewModel = SignInViewModel(services())
        start(viewModel)
        // Nothing collects the effects, so these fill the channel's buffer.
        repeat(EFFECT_BUFFER) { viewModel.onCreateAccount() }

        viewModel.onSignIn()
        runCurrent()

        assertEquals(SignInPhase.SignedOut(SignInError.FAILED), viewModel.phase)
    }

    @Test
    fun `a failed attempt can be tried again`() = runTest(main) {
        val exchange = FakeExchange(failure = SignInError.NETWORK)
        val viewModel = SignInViewModel(services(exchange = exchange))
        start(viewModel)
        callbacks.receive(pressSignIn(viewModel).allowed())
        runCurrent()

        exchange.failure = null
        callbacks.receive(pressSignIn(viewModel).allowed())
        runCurrent()

        assertEquals(SignInPhase.SignedIn(Access.UNLOCKED), viewModel.phase)
        assertNotEquals(exchange.grants[0].codeVerifier, exchange.grants[1].codeVerifier)
    }

    @Test
    fun `a second press while signing in starts nothing`() = runTest(main) {
        val keys = FakeKeys()
        val viewModel = SignInViewModel(services(keys = keys))
        start(viewModel)
        pressSignIn(viewModel)

        viewModel.onSignIn()
        runCurrent()

        assertEquals(1, keys.asks)
        assertEquals(SignInPhase.SigningIn, viewModel.phase)
    }

    @Test
    fun `a press before the token store answers starts nothing`() = runTest(main) {
        val keys = FakeKeys()
        val viewModel = SignInViewModel(services(keys = keys))

        viewModel.onSignIn()
        runCurrent()

        assertEquals(0, keys.asks)
        assertEquals(SignInPhase.Starting, viewModel.phase)
    }

    @Test
    fun `leaving the app before the browser opens cancels nothing`() = runTest(main) {
        val gate = CompletableDeferred<Unit>()
        val viewModel = SignInViewModel(services(keys = FakeKeys(gate = gate)))
        start(viewModel)
        viewModel.onSignIn()
        runCurrent()

        viewModel.onBackground()
        viewModel.onForeground()
        gate.complete(Unit)
        runCurrent()

        assertEquals(SignInPhase.SigningIn, viewModel.phase)
    }

    @Test
    fun `coming back with the callback keeps the sign-in going`() = runTest(main) {
        val gate = CompletableDeferred<Unit>()
        val viewModel = SignInViewModel(services(exchange = FakeExchange(gate = gate)))
        start(viewModel)
        val page = pressSignIn(viewModel)

        viewModel.onBackground()
        callbacks.receive(page.allowed())
        viewModel.onForeground()
        runCurrent()
        val whileExchanging = viewModel.phase
        gate.complete(Unit)
        runCurrent()

        assertEquals(SignInPhase.SigningIn, whileExchanging)
        assertEquals(SignInPhase.SignedIn(Access.UNLOCKED), viewModel.phase)
    }

    @Test
    fun `a page reported open after its attempt ended starts no wait for the browser`() = runTest(main) {
        val viewModel = SignInViewModel(services())
        start(viewModel)
        viewModel.onSignIn()
        val first = AuthorizeUrl((viewModel.effects.first() as SignInEffect.OpenAuthorizePage).url)
        // A browser that answers at once, as the stub's does: the callback comes before the report.
        callbacks.receive(first.denied())
        runCurrent()
        viewModel.onAuthorizePage(opened = true)

        viewModel.onSignIn()
        viewModel.effects.first()
        viewModel.onBackground()
        viewModel.onForeground()
        runCurrent()

        assertEquals(SignInPhase.SigningIn, viewModel.phase)
    }

    @Test
    fun `a device already signed in asks about the plan at launch and shows no Sign in screen`() = runTest(main) {
        val access = FakeAccess(AppAccess.UNLOCKED)
        val viewModel = SignInViewModel(services(store = FakeStore(signedIn = true), access = access))

        viewModel.uiState.test {
            assertEquals(SignInPhase.Starting, awaitItem().phase)
            start(viewModel)
            assertEquals(SignInPhase.SignedIn(Access.CHECKING), awaitItem().phase)
            assertEquals(SignInPhase.SignedIn(Access.UNLOCKED), awaitItem().phase)
            expectNoEvents()
        }
        assertEquals(1, access.asks)
    }

    @Test
    fun `a return to the front asks again when the server could not be asked`() = runTest(main) {
        val access = FakeAccess(AppAccess.UNKNOWN)
        val viewModel = SignInViewModel(services(store = FakeStore(signedIn = true), access = access))
        start(viewModel)

        access.answer = AppAccess.LOCKED
        start(viewModel)

        assertEquals(2, access.asks)
        assertEquals(SignInPhase.Locked, viewModel.phase)
    }

    @Test
    fun `a return to the front asks nothing once the plan is known to include the app`() = runTest(main) {
        val access = FakeAccess(AppAccess.UNLOCKED)
        val viewModel = SignInViewModel(services(store = FakeStore(signedIn = true), access = access))
        start(viewModel)

        start(viewModel)

        assertEquals(1, access.asks)
    }

    @Test
    fun `a locked person stays locked while the server cannot be asked`() = runTest(main) {
        val access = FakeAccess(AppAccess.LOCKED)
        val viewModel = SignInViewModel(services(store = FakeStore(signedIn = true), access = access))
        start(viewModel)

        access.answer = AppAccess.UNKNOWN
        start(viewModel)

        assertEquals(2, access.asks)
        assertEquals(SignInPhase.Locked, viewModel.phase)
    }

    @Test
    fun `a sign-out anywhere shows Sign in again`() = runTest(main) {
        val store = FakeStore(signedIn = true)
        val viewModel = SignInViewModel(services(store = store))
        start(viewModel)

        store.signOut()
        runCurrent()

        assertEquals(SignInPhase.SignedOut(), viewModel.phase)
        assertTrue(viewModel.uiState.value.showsScreen)
    }

    @Test
    fun `a locked person who is signed out sees Sign in, not the panel`() = runTest(main) {
        val store = FakeStore(signedIn = true)
        val viewModel = SignInViewModel(services(store = store, access = FakeAccess(AppAccess.LOCKED)))
        start(viewModel)

        store.signOut()
        runCurrent()

        assertEquals(SignInPhase.SignedOut(), viewModel.phase)
    }

    @Test
    fun `an answer about the plan that comes after a sign-out is dropped`() = runTest(main) {
        val gate = CompletableDeferred<Unit>()
        val store = FakeStore(signedIn = true)
        val access = FakeAccess(AppAccess.LOCKED, gate = gate, ignoresCancel = true)
        val viewModel = SignInViewModel(services(store = store, access = access))
        start(viewModel)

        store.signOut()
        runCurrent()
        gate.complete(Unit)
        runCurrent()

        assertEquals(SignInPhase.SignedOut(), viewModel.phase)
    }

    @Test
    fun `a later ask about the plan replaces one still on its way`() = runTest(main) {
        val gate = CompletableDeferred<Unit>()
        val access = FakeAccess(AppAccess.UNKNOWN)
        val viewModel = SignInViewModel(services(store = FakeStore(signedIn = true), access = access))
        start(viewModel)

        access.gate = gate
        viewModel.onForeground()
        runCurrent()
        access.gate = null
        access.answer = AppAccess.UNLOCKED
        viewModel.onForeground()
        runCurrent()
        val answered = viewModel.phase
        access.answer = AppAccess.LOCKED
        gate.complete(Unit)
        runCurrent()

        assertEquals(SignInPhase.SignedIn(Access.UNLOCKED), answered)
        assertEquals(SignInPhase.SignedIn(Access.UNLOCKED), viewModel.phase)
    }

    @Test
    fun `a save that fails after the pair was stored shows the signed-in app`() = runTest(main) {
        val viewModel = SignInViewModel(services(store = FakeStore(failsAfterSaving = true)))
        start(viewModel)

        callbacks.receive(pressSignIn(viewModel).allowed())
        runCurrent()

        assertEquals(SignInPhase.SignedIn(Access.UNLOCKED), viewModel.phase)
    }

    @Test
    fun `a token store that cannot be read is read again on the next return to the front`() = runTest(main) {
        val viewModel = SignInViewModel(services(store = FakeStore(readFailures = 1)))

        start(viewModel)
        val afterTheFailedRead = viewModel.phase
        start(viewModel)

        assertEquals(SignInPhase.Starting, afterTheFailedRead)
        assertEquals(SignInPhase.SignedOut(), viewModel.phase)
    }

    @Test
    fun `the token store is watched once however often the app comes to the front`() = runTest(main) {
        val access = FakeAccess(AppAccess.UNLOCKED)
        val store = FakeStore()
        val viewModel = SignInViewModel(services(store = store, access = access))
        start(viewModel)
        start(viewModel)

        callbacks.receive(pressSignIn(viewModel).allowed())
        runCurrent()

        assertEquals(listOf(1, 1), listOf(store.watches, access.asks))
    }

    @Test
    fun `the first point names what the device approves with, read again at each return to the front`() =
        runTest(main) {
            security.unlock = ApprovalUnlock.BIOMETRIC
            val viewModel = SignInViewModel(services())
            val atLaunch = viewModel.uiState.value

            security.unlock = ApprovalUnlock.DEVICE_CREDENTIAL
            start(viewModel)

            assertEquals(ApprovalUnlock.BIOMETRIC, atLaunch.unlock)
            assertEquals(ApprovalUnlock.DEVICE_CREDENTIAL, viewModel.uiState.value.unlock)
        }

    @Test
    fun `New to Stride opens sign-up on the server`() = runTest(main) {
        val viewModel = SignInViewModel(services())

        viewModel.onCreateAccount()

        assertEquals(
            SignInEffect.OpenWebPage("https://www.stridelikeaboss.com/users/register"),
            viewModel.effects.first()
        )
    }

    @Test
    fun `See the plans opens pricing on the server`() = runTest(main) {
        val viewModel = SignInViewModel(services())

        viewModel.onSeePlans()

        assertEquals(SignInEffect.OpenWebPage("https://www.stridelikeaboss.com/pricing"), viewModel.effects.first())
    }

    @Test
    fun `the activity opens the authorize page with the services' browser`() {
        assertSame(browser, SignInViewModel(services()).browser)
    }

    @Test
    fun `a build with no stub ignores the launch extra that asks for one`() {
        val launch = SavedStateHandle(mapOf(SignInViewModel.STUB_EXTRA to "allow"))

        val viewModel = SignInViewModel({ services() }, Optional.empty(), launch)

        assertSame(browser, viewModel.browser)
    }

    @Test
    fun `a debug build launched with a stub's name signs in through the stub`() {
        val stubBrowser = AuthorizeBrowser { _, _ -> false }
        val stub = SignInServices(
            flow = services().flow,
            access = FakeAccess(),
            signedIn = FakeStore().signedIn,
            security = security,
            browser = stubBrowser,
            web = StrideWeb(server),
            device = { DeviceDetails.of(name = "Stub", deviceClass = DeviceClass.PHONE) }
        )
        val source = StubSignInSource { mode -> stub.takeIf { mode == "allow" } }
        // The extra's name as adb sends it, which docs/android-sign-in.md gives.
        val launch = SavedStateHandle(mapOf("stride.stubSignIn" to "allow"))

        val viewModel = SignInViewModel({ services() }, Optional.of(source), launch)

        assertSame(stubBrowser, viewModel.browser)
    }

    @Test
    fun `a debug build launched with no stub's name signs in for real`() {
        val asked = mutableListOf<String?>()
        val source = StubSignInSource { mode ->
            asked += mode
            null
        }

        val viewModel = SignInViewModel({ services() }, Optional.of(source), SavedStateHandle())

        assertEquals(listOf<String?>(null), asked)
        assertSame(browser, viewModel.browser)
    }

    @Test
    fun `a return to the front with the browser still beside the app keeps the sign-in waiting`() = runTest(main) {
        val viewModel = SignInViewModel(services())
        start(viewModel)
        pressSignIn(viewModel)

        viewModel.onForeground()
        runCurrent()

        assertEquals(SignInPhase.SigningIn, viewModel.phase)
    }

    @Test
    fun `a browser the app never left starts no wait in the next attempt`() = runTest(main) {
        val viewModel = SignInViewModel(services(exchange = FakeExchange(failure = SignInError.FAILED)))
        start(viewModel)
        callbacks.receive(pressSignIn(viewModel).allowed())
        runCurrent()
        val afterTheRefusedCode = viewModel.phase

        viewModel.onSignIn()
        viewModel.effects.first()
        viewModel.onBackground()
        viewModel.onForeground()
        runCurrent()

        assertEquals(SignInPhase.SignedOut(SignInError.FAILED), afterTheRefusedCode)
        assertEquals(SignInPhase.SigningIn, viewModel.phase)
    }

    @Test
    fun `a save that fails after the pair was stored shows no problem while the plan is asked about`() = runTest(main) {
        val access = FakeAccess(gate = CompletableDeferred())
        val viewModel = SignInViewModel(services(store = FakeStore(failsAfterSaving = true), access = access))
        start(viewModel)

        callbacks.receive(pressSignIn(viewModel).allowed())
        runCurrent()

        assertEquals(SignInPhase.SignedIn(Access.CHECKING), viewModel.phase)
    }

    @Test
    fun `a locked person stays on the panel while the token store is read again`() = runTest(main) {
        val store = FakeStore(signedIn = true)
        val access = FakeAccess(AppAccess.LOCKED)
        val viewModel = SignInViewModel(services(store = store, access = access))
        start(viewModel)
        store.loseReads()
        runCurrent()
        access.gate = CompletableDeferred()

        start(viewModel)

        assertEquals(2, store.watches)
        assertEquals(SignInPhase.Locked, viewModel.phase)
    }

    @Test
    fun `a signed-in device asks nothing about the plan while the token store is read again`() = runTest(main) {
        val store = FakeStore(signedIn = true)
        val access = FakeAccess(AppAccess.UNLOCKED)
        val viewModel = SignInViewModel(services(store = store, access = access))
        start(viewModel)
        store.loseReads()
        runCurrent()

        start(viewModel)

        assertEquals(listOf(2, 1), listOf(store.watches, access.asks))
    }

    @Test
    fun `a sign-in keeps waiting while the token store is read again`() = runTest(main) {
        val store = FakeStore()
        val viewModel = SignInViewModel(services(store = store))
        start(viewModel)
        store.loseReads()
        runCurrent()
        pressSignIn(viewModel)

        start(viewModel)

        assertEquals(2, store.watches)
        assertEquals(SignInPhase.SigningIn, viewModel.phase)
    }

    @Test
    fun `a problem stays on the screen while the token store is read again`() = runTest(main) {
        val store = FakeStore()
        val exchange = FakeExchange(failure = SignInError.NETWORK)
        val viewModel = SignInViewModel(services(exchange = exchange, store = store))
        start(viewModel)
        callbacks.receive(pressSignIn(viewModel).allowed())
        runCurrent()
        store.loseReads()
        runCurrent()

        start(viewModel)

        assertEquals(2, store.watches)
        assertEquals(SignInPhase.SignedOut(SignInError.NETWORK), viewModel.phase)
    }

    private companion object {
        /** `Channel.BUFFERED`'s size, which kotlinx.coroutines documents as 64. */
        const val EFFECT_BUFFER = 64
    }
}
