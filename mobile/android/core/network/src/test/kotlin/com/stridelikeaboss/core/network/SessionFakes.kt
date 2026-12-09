package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.auth.SessionTokens
import com.stridelikeaboss.core.auth.SessionWriter
import com.stridelikeaboss.core.auth.TokenPair
import com.stridelikeaboss.core.auth.TokenStoreException
import java.io.IOException
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.yield

internal val FIRST = TokenPair(accessToken = "access-one", refreshToken = "refresh-one")
internal val SECOND = TokenPair(accessToken = "access-two", refreshToken = "refresh-two")
internal val OTHER = TokenPair(accessToken = "access-other", refreshToken = "refresh-other")

/**
 * An in-memory token store whose calls fail a set number of times, as the
 * Keystore can refuse for a while. Each read and rotation suspends first, as
 * DataStore's do, so two callers can interleave unless something holds them apart.
 */
@OptIn(SessionWriter::class)
internal class FakeSessionTokens(@Volatile var pair: TokenPair? = FIRST) : SessionTokens {
    var readFailures = 0
    var rotateFailures = 0
    var clearFailures = 0

    /** Runs before a rotation compares, to stand for a write that came first. */
    var beforeRotate: () -> Unit = {}
    val reads = AtomicInteger()
    val rotations = AtomicInteger()
    val clears = AtomicInteger()

    override suspend fun read(): TokenPair? {
        yield()
        return readNow()
    }

    private fun readNow(): TokenPair? = synchronized(this) {
        reads.incrementAndGet()
        if (readFailures > 0) {
            readFailures--
            throw failure()
        }
        pair
    }

    /** Stops for a cancelled caller, as DataStore's write does. */
    override suspend fun rotate(previous: TokenPair, next: TokenPair): Boolean {
        yield()
        return rotateNow(previous, next)
    }

    private fun rotateNow(previous: TokenPair, next: TokenPair): Boolean = synchronized(this) {
        rotations.incrementAndGet()
        if (rotateFailures > 0) {
            rotateFailures--
            throw failure()
        }
        beforeRotate()
        if (pair != previous) return false
        pair = next
        true
    }

    override suspend fun clear(): Unit = synchronized(this) {
        clears.incrementAndGet()
        if (clearFailures > 0) {
            clearFailures--
            throw failure()
        }
        pair = null
    }

    private fun failure() = TokenStoreException(IOException("the Keystore refused"))
}

/** The [E] that [block] fails with; any other outcome fails the test. */
internal suspend inline fun <reified E : Throwable> failure(block: () -> Unit): E {
    val thrown = try {
        block()
        null
    } catch (e: Throwable) {
        e
    }
    if (thrown is E) return thrown
    throw AssertionError("expected ${E::class.simpleName}, got $thrown", thrown)
}

/** Counts its runs, and fails with [failure] when one is given. */
internal class RecordingCleanup(private val failure: Throwable? = null) : SessionCleanup {
    val runs = AtomicInteger()

    override suspend fun clearForSignOut() {
        runs.incrementAndGet()
        failure?.let { throw it }
    }
}

/** A refresher that answers from a list, one answer a call, and counts the calls. */
internal class ScriptedRefresher(vararg outcomes: RefreshOutcome) : TokenRefresher {
    private val answers = ArrayDeque(outcomes.toList())
    val tokensSent = mutableListOf<String>()

    @Synchronized
    override fun refresh(refreshToken: String): RefreshOutcome {
        tokensSent += refreshToken
        return answers.removeFirst()
    }
}
