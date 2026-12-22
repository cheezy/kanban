package com.stridelikeaboss.app.widget

import com.stridelikeaboss.core.auth.TokenStoreException
import com.stridelikeaboss.core.push.WidgetRefresher
import java.io.IOException
import kotlin.time.Duration.Companion.hours
import kotlin.time.Duration.Companion.milliseconds
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** When a sign-in or a sign-out draws the widget again. */
class WidgetSignInWatcherTest {
    private var refreshes = 0
    private val widgets = WidgetRefresher { refreshes++ }

    @Test
    fun `the answer at launch refreshes the widget`() = runTest {
        watch(MutableStateFlow(true))

        assertEquals(1, refreshes)
    }

    @Test
    fun `a sign-out refreshes the widget`() = runTest {
        val signedIn = MutableStateFlow(true)
        watch(signedIn)

        signedIn.value = false
        runCurrent()

        assertEquals(2, refreshes)
    }

    @Test
    fun `a sign-in after a sign-out refreshes the widget`() = runTest {
        val signedIn = MutableStateFlow(true)
        watch(signedIn)
        signedIn.value = false
        runCurrent()

        signedIn.value = true
        runCurrent()

        assertEquals(3, refreshes)
    }

    @Test
    fun `each sign-out runs what a sign-out does`() = runTest {
        var signOuts = 0
        val signedIn = MutableStateFlow(true)
        WidgetSignInWatcher(signedIn, widgets, backgroundScope, onSignedOut = { signOuts++ }).start()
        runCurrent()
        assertEquals("not while signed in", 0, signOuts)

        signedIn.value = false
        runCurrent()
        assertEquals(1, signOuts)

        signedIn.value = true
        runCurrent()
        assertEquals("not at the next sign-in", 1, signOuts)
    }

    @Test
    fun `a start that finds the person signed out runs what a sign-out does`() = runTest {
        var signOuts = 0

        WidgetSignInWatcher(MutableStateFlow(false), widgets, backgroundScope, onSignedOut = { signOuts++ }).start()
        runCurrent()

        assertEquals(1, signOuts)
    }

    @Test
    fun `starting twice watches once`() = runTest {
        val watcher = WidgetSignInWatcher(MutableStateFlow(true), widgets, backgroundScope)

        watcher.start()
        watcher.start()
        runCurrent()

        assertEquals(1, refreshes)
    }

    @Test
    fun `a store that cannot be read is asked again after a second`() = runTest {
        val store = LockedStore(refusals = 1)
        watch(store.signedIn)
        assertEquals("no answer yet", 0, refreshes)

        advanceTimeBy(WidgetSignInWatcher.FIRST_PAUSE)
        assertEquals("not before the second is over", 1, store.asked)
        runCurrent()

        assertEquals(2, store.asked)
        assertEquals(1, refreshes)
    }

    @Test
    fun `each refusal in a row doubles the pause`() = runTest {
        val store = LockedStore()
        watch(store.signedIn)

        // Asked at 0, 1, 3 and 7 seconds.
        advanceTimeBy(WidgetSignInWatcher.FIRST_PAUSE * 7)
        assertEquals(3, store.asked)
        runCurrent()

        assertEquals(4, store.asked)
    }

    @Test
    fun `the pause stops growing at five minutes`() = runTest {
        val store = LockedStore()
        watch(store.signedIn)
        advanceTimeBy(1.hours)
        val before = store.asked

        advanceTimeBy(WidgetSignInWatcher.LONGEST_PAUSE * 3 + 1.milliseconds)

        assertEquals(before + 3, store.asked)
    }

    @Test
    fun `a failure that is not the store's is not asked again`() = runTest {
        var asked = 0
        val failures = mutableListOf<Throwable>()
        val scope = CoroutineScope(
            backgroundScope.coroutineContext + SupervisorJob() + CoroutineExceptionHandler { _, e -> failures += e }
        )
        val broken = flow<Boolean> {
            asked++
            throw IllegalStateException("not the store")
        }

        WidgetSignInWatcher(broken, widgets, scope).start()
        advanceTimeBy(1.hours)

        assertEquals(1, asked)
        assertTrue(failures.single() is IllegalStateException)
    }

    private fun TestScope.watch(signedIn: Flow<Boolean>) {
        WidgetSignInWatcher(signedIn, widgets, backgroundScope).start()
        runCurrent()
    }

    /** A token store the Keystore refuses for the first [refusals] reads, and then one that is signed in. */
    private class LockedStore(refusals: Int = Int.MAX_VALUE) {
        var asked = 0
        val signedIn: Flow<Boolean> = flow {
            asked++
            if (asked <= refusals) throw TokenStoreException(IOException("not now"))
            emit(true)
        }
    }
}
