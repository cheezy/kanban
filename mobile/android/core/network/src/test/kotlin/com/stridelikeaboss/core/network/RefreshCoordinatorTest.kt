package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.auth.TokenPair
import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlin.coroutines.cancellation.CancellationException
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.currentTime
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class RefreshCoordinatorTest {
    private val tokens = FakeSessionTokens()

    private fun TestScope.coordinator(refresher: TokenRefresher, vararg cleanups: SessionCleanup): RefreshCoordinator =
        RefreshCoordinator(tokens, refresher, cleanups.toSet(), UnconfinedTestDispatcher(testScheduler))

    @Test
    fun `a token another request already replaced is sent without a refresh`() = runTest {
        val refresher = ScriptedRefresher()
        tokens.pair = SECOND

        assertEquals(SECOND, coordinator(refresher).replacing(FIRST.accessToken))
        assertEquals(emptyList<String>(), refresher.tokensSent)
    }

    @Test
    fun `a refresh sends the stored refresh token and stores the new pair`() = runTest {
        val refresher = ScriptedRefresher(RefreshOutcome.Refreshed(SECOND))

        assertEquals(SECOND, coordinator(refresher).replacing(FIRST.accessToken))
        assertEquals(listOf("refresh-one"), refresher.tokensSent)
        assertEquals(SECOND, tokens.pair)
    }

    @Test
    fun `two callers at once share one refresh`() = runTest {
        val refresher = ScriptedRefresher(RefreshOutcome.Refreshed(SECOND), RefreshOutcome.Refreshed(OTHER))
        val coordinator = RefreshCoordinator(tokens, refresher, emptySet(), StandardTestDispatcher(testScheduler))

        val answers = List(2) { async { coordinator.replacing(FIRST.accessToken) } }.awaitAll()

        assertEquals(listOf(SECOND, SECOND), answers)
        assertEquals(listOf("refresh-one"), refresher.tokensSent)
        assertEquals(SECOND, tokens.pair)
    }

    @Test
    fun `a second caller waits while a refused refresh signs out`() = runTest {
        // The clear's pause between tries suspends the sign-out; only the lock
        // keeps the second caller from sending the refused token again then.
        tokens.clearFailures = 1
        val refresher = ScriptedRefresher(RefreshOutcome.Refused, RefreshOutcome.Refused)
        val coordinator = RefreshCoordinator(tokens, refresher, emptySet(), StandardTestDispatcher(testScheduler))

        List(2) {
            async { failure<SessionException.SignedOut> { coordinator.replacing(FIRST.accessToken) } }
        }.awaitAll()

        assertEquals(listOf("refresh-one"), refresher.tokensSent)
        assertEquals(null, tokens.pair)
    }

    @Test
    fun `a sign-out during the refresh ends it signed out`() = runTest {
        tokens.beforeRotate = { tokens.pair = null }
        val coordinator = coordinator(ScriptedRefresher(RefreshOutcome.Refreshed(SECOND)))

        failure<SessionException.SignedOut> { coordinator.replacing(FIRST.accessToken) }
        assertEquals(null, tokens.pair)
    }

    @Test
    fun `a sign-in during the refresh is used in place of the new pair`() = runTest {
        tokens.beforeRotate = { tokens.pair = OTHER }
        val coordinator = coordinator(ScriptedRefresher(RefreshOutcome.Refreshed(SECOND)))

        assertEquals(OTHER, coordinator.replacing(FIRST.accessToken))
        assertEquals(OTHER, coordinator.current())
    }

    @Test
    fun `a new pair the store refuses is sent from memory and stored later`() = runTest {
        tokens.rotateFailures = 1
        val coordinator = coordinator(ScriptedRefresher(RefreshOutcome.Refreshed(SECOND)))

        assertEquals(SECOND, coordinator.replacing(FIRST.accessToken))
        assertEquals(FIRST, tokens.pair)

        assertEquals(SECOND, coordinator.current())
        assertEquals(SECOND, tokens.pair)
    }

    @Test
    fun `a sign-in while a new pair waits to be stored is used in its place`() = runTest {
        tokens.rotateFailures = 2
        val coordinator = coordinator(ScriptedRefresher(RefreshOutcome.Refreshed(SECOND)))
        assertEquals(SECOND, coordinator.replacing(FIRST.accessToken))

        tokens.pair = OTHER

        assertEquals(OTHER, coordinator.current())
        assertEquals(OTHER, tokens.pair)
    }

    @Test
    fun `a refresh whose caller is cancelled still stores the new pair`() = runTest {
        val started = CountDownLatch(1)
        val release = CountDownLatch(1)
        val refresher = TokenRefresher {
            started.countDown()
            release.await(WAIT_SECONDS, TimeUnit.SECONDS)
            RefreshOutcome.Refreshed(SECOND)
        }
        val pool = Executors.newSingleThreadExecutor().asCoroutineDispatcher()
        val coordinator = RefreshCoordinator(tokens, refresher, emptySet(), pool)

        val caller = launch { coordinator.replacing(FIRST.accessToken) }
        runCurrent()
        assertTrue(started.await(WAIT_SECONDS, TimeUnit.SECONDS))
        caller.cancel()
        release.countDown()
        caller.join()
        pool.close()

        assertEquals(SECOND, tokens.pair)
    }

    @Test
    fun `a pair held in memory is refreshed with its own token and replaces the stored one`() = runTest {
        tokens.rotateFailures = 2
        val third = TokenPair("access-three", "refresh-three")
        val refresher = ScriptedRefresher(RefreshOutcome.Refreshed(SECOND), RefreshOutcome.Refreshed(third))
        val coordinator = coordinator(refresher)

        assertEquals(SECOND, coordinator.replacing(FIRST.accessToken))
        assertEquals(third, coordinator.replacing(SECOND.accessToken))

        assertEquals(listOf("refresh-one", "refresh-two"), refresher.tokensSent)
        assertEquals(third, tokens.pair)
    }

    @Test
    fun `a store that fails during the refresh fails it without a sign-out`() = runTest {
        val refresher = ScriptedRefresher()
        tokens.readFailures = 1

        failure<SessionException.TokenStoreUnavailable> { coordinator(refresher).replacing(FIRST.accessToken) }
        assertEquals(FIRST, tokens.pair)
        assertEquals(emptyList<String>(), refresher.tokensSent)
    }

    @Test
    fun `an unavailable refresh keeps the pair`() = runTest {
        val cleanup = RecordingCleanup()
        val coordinator = coordinator(ScriptedRefresher(RefreshOutcome.Unavailable), cleanup)

        failure<SessionException.RefreshUnavailable> { coordinator.replacing(FIRST.accessToken) }
        assertEquals(FIRST, tokens.pair)
        assertEquals(FIRST, coordinator.current())
        assertEquals(0, cleanup.runs.get())
    }

    @Test
    fun `a refused refresh tries the clear again when it fails`() = runTest {
        tokens.clearFailures = 1
        val coordinator = coordinator(ScriptedRefresher(RefreshOutcome.Refused))

        failure<SessionException.SignedOut> { coordinator.replacing(FIRST.accessToken) }
        assertEquals(2, tokens.clears.get())
        assertEquals(null, tokens.pair)
    }

    @Test
    fun `the clear waits between its tries`() = runTest {
        tokens.clearFailures = 2
        val coordinator = coordinator(ScriptedRefresher(RefreshOutcome.Refused))

        failure<SessionException.SignedOut> { coordinator.replacing(FIRST.accessToken) }
        assertEquals(3, tokens.clears.get())
        assertEquals(200L, currentTime)
    }

    @Test
    fun `a refused refresh leaves a sign-in that came during it`() = runTest {
        val cleanup = RecordingCleanup()
        val refresher = TokenRefresher {
            tokens.pair = OTHER
            RefreshOutcome.Refused
        }
        val coordinator = coordinator(refresher, cleanup)

        assertEquals(OTHER, coordinator.replacing(FIRST.accessToken))
        assertEquals(OTHER, tokens.pair)
        assertEquals(0, tokens.clears.get())
        assertEquals(0, cleanup.runs.get())
    }

    @Test
    fun `a refused refresh after a sign-out during it clears nothing more`() = runTest {
        val cleanup = RecordingCleanup()
        val refresher = TokenRefresher {
            tokens.pair = null
            RefreshOutcome.Refused
        }
        val coordinator = coordinator(refresher, cleanup)

        failure<SessionException.SignedOut> { coordinator.replacing(FIRST.accessToken) }
        assertEquals(0, tokens.clears.get())
        assertEquals(0, cleanup.runs.get())
    }

    @Test
    fun `a refused refresh clears when the store cannot say what it holds`() = runTest {
        val refresher = TokenRefresher {
            tokens.readFailures = 1
            RefreshOutcome.Refused
        }
        val coordinator = coordinator(refresher)

        failure<SessionException.SignedOut> { coordinator.replacing(FIRST.accessToken) }
        assertEquals(1, tokens.clears.get())
        assertEquals(null, tokens.pair)
    }

    @Test
    fun `a pair the store would not clear is never sent again`() = runTest {
        tokens.clearFailures = RefreshCoordinator.CLEAR_TRIES
        val coordinator = coordinator(ScriptedRefresher(RefreshOutcome.Refused))

        failure<SessionException.SignedOut> { coordinator.replacing(FIRST.accessToken) }
        assertEquals(3, tokens.clears.get())
        assertEquals(FIRST, tokens.pair)
        failure<SessionException.SignedOut> { coordinator.current() }
    }

    @Test
    fun `a pair the store would not clear is cleared once the store lets go`() = runTest {
        tokens.clearFailures = RefreshCoordinator.CLEAR_TRIES
        val coordinator = coordinator(ScriptedRefresher(RefreshOutcome.Refused))
        failure<SessionException.SignedOut> { coordinator.replacing(FIRST.accessToken) }

        failure<SessionException.SignedOut> { coordinator.current() }

        assertEquals(RefreshCoordinator.CLEAR_TRIES + 1, tokens.clears.get())
        assertEquals(null, tokens.pair)
    }

    @Test
    fun `a pair the store still would not clear is tried again on each ask`() = runTest {
        tokens.clearFailures = RefreshCoordinator.CLEAR_TRIES * 2
        val coordinator = coordinator(ScriptedRefresher(RefreshOutcome.Refused))
        failure<SessionException.SignedOut> { coordinator.replacing(FIRST.accessToken) }

        failure<SessionException.SignedOut> { coordinator.current() }

        assertEquals(RefreshCoordinator.CLEAR_TRIES * 2, tokens.clears.get())
        assertEquals(FIRST, tokens.pair)
    }

    @Test
    fun `a new sign-in after a pair the store would not clear is sent`() = runTest {
        tokens.clearFailures = RefreshCoordinator.CLEAR_TRIES
        val coordinator = coordinator(ScriptedRefresher(RefreshOutcome.Refused))
        failure<SessionException.SignedOut> { coordinator.replacing(FIRST.accessToken) }

        tokens.pair = OTHER

        assertEquals(OTHER, coordinator.current())
    }

    @Test
    fun `every cleanup runs when one fails`() = runTest {
        val failing = RecordingCleanup(IOException("the cache is locked"))
        val other = RecordingCleanup()
        val coordinator = coordinator(ScriptedRefresher(RefreshOutcome.Refused), failing, other)

        failure<SessionException.SignedOut> { coordinator.replacing(FIRST.accessToken) }
        assertEquals(1, failing.runs.get())
        assertEquals(1, other.runs.get())
    }

    @Test
    fun `a cleanup that throws a cancellation fails like any other`() = runTest {
        val cancelled = RecordingCleanup(CancellationException("cancelled"))
        val other = RecordingCleanup()
        val coordinator = coordinator(ScriptedRefresher(RefreshOutcome.Refused), cancelled, other)

        failure<SessionException.SignedOut> { coordinator.replacing(FIRST.accessToken) }
        assertEquals(1, other.runs.get())
        assertEquals(null, tokens.pair)
    }

    private companion object {
        const val WAIT_SECONDS = 5L
    }
}
