package com.stridelikeaboss.core.push

import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.google.android.gms.tasks.Task
import com.google.android.gms.tasks.TaskCompletionSource
import com.google.android.gms.tasks.Tasks
import java.io.IOException
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** What each of Firebase's answers comes to. */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(AndroidJUnit4::class)
class FirebasePushTokensTest {
    @Test
    fun `the token Firebase gives is the token`() = runTest {
        assertEquals("example-token", tokens { Tasks.forResult("example-token") }.current())
    }

    @Test
    fun `a service that cannot be reached is no token`() = runTest {
        assertNull(tokens { Tasks.forException(IOException("SERVICE_NOT_AVAILABLE")) }.current())
    }

    @Test
    fun `missing Google Play services is no token`() = runTest {
        assertNull(tokens { Tasks.forException(IOException("MISSING_INSTANCEID_SERVICE")) }.current())
    }

    @Test
    fun `a request Firebase cancelled is no token`() = runTest {
        assertNull(tokens { Tasks.forCanceled() }.current())
    }

    @Test
    fun `a refusal for a Firebase that is not ready is no token`() = runTest {
        assertNull(tokens { throw IllegalStateException("not initialised") }.current())
    }

    @Test
    fun `a refusal for a build value is no token`() = runTest {
        assertNull(tokens { throw IllegalArgumentException("bad app id") }.current())
    }

    @Test
    fun `a refusal by Google Play services is no token`() = runTest {
        assertNull(tokens { throw SecurityException("unknown calling package") }.current())
    }

    @Test
    fun `with no Firebase app there is no token`() = runTest {
        assertNull(FirebasePushTokens.create(ApplicationProvider.getApplicationContext()).current())
    }

    @Test
    fun `with no Firebase app delete does nothing`() = runTest {
        val tokens = FirebasePushTokens.create(ApplicationProvider.getApplicationContext())

        tokens.delete()

        assertNull(tokens.current())
    }

    @Test
    fun `a token asked for during a deletion waits for it`() = runTest {
        val deletion = TaskCompletionSource<Void>()
        var asked = false
        val tokens = FirebasePushTokens(
            ask = {
                asked = true
                Tasks.forResult("example-token-two")
            },
            drop = { deletion.task }
        )
        tokens.delete()

        val token = async { tokens.current() }
        runCurrent()
        assertFalse(asked)

        deletion.setResult(null)
        assertEquals("example-token-two", token.await())
    }

    @Test
    fun `a failed deletion does not stop the next token`() = runTest {
        val tokens = FirebasePushTokens(
            ask = { Tasks.forResult("example-token") },
            drop = { Tasks.forException(IOException("SERVICE_NOT_AVAILABLE")) }
        )

        tokens.delete()

        assertEquals("example-token", tokens.current())
    }

    @Test
    fun `a refused deletion does not stop the next token`() = runTest {
        val tokens = FirebasePushTokens(
            ask = { Tasks.forResult("example-token") },
            drop = { throw IllegalStateException("not initialised") }
        )

        tokens.delete()

        assertEquals("example-token", tokens.current())
    }

    @Test
    fun `a deletion says it is done once Firebase has deleted the token`() {
        val deletion = TaskCompletionSource<Void>()
        var done = 0
        FirebasePushTokens(ask = { null }, drop = { deletion.task }).delete { done++ }
        assertEquals(0, done)

        deletion.setResult(null)

        assertEquals(1, done)
    }

    @Test
    fun `a deletion that failed never says it is done`() {
        var done = 0

        FirebasePushTokens(ask = { null }, drop = { Tasks.forException(IOException("SERVICE_NOT_AVAILABLE")) })
            .delete { done++ }

        assertEquals(0, done)
    }

    @Test
    fun `a deletion Firebase refused at once never says it is done`() {
        var done = 0

        FirebasePushTokens(ask = { null }, drop = { throw IllegalStateException("not initialised") }).delete { done++ }

        assertEquals(0, done)
    }

    @Test
    fun `a deletion Firebase finished needs no other try`() = runTest {
        assertTrue(deleting { Tasks.forResult(null) }.deleted())
    }

    @Test
    fun `a deletion that failed needs another try`() = runTest {
        assertFalse(deleting { Tasks.forException(IOException("SERVICE_NOT_AVAILABLE")) }.deleted())
    }

    @Test
    fun `a deletion Firebase cancelled needs another try`() = runTest {
        assertFalse(deleting { Tasks.forCanceled() }.deleted())
    }

    @Test
    fun `a deletion with no Firebase needs no other try`() = runTest {
        assertTrue(deleting { null }.deleted())
    }

    @Test
    fun `whether a deletion worked is known only once it ends`() = runTest {
        val deletion = TaskCompletionSource<Void>()
        val deleted = async { deleting { deletion.task }.deleted() }
        runCurrent()
        assertFalse(deleted.isCompleted)

        deletion.setResult(null)

        assertTrue(deleted.await())
    }

    @Test
    fun `a caller that is cancelled stops rather than reading no token`() = runTest {
        var read = false
        val waiting = async {
            tokens { TaskCompletionSource<String>().task }.current()
            read = true
        }
        runCurrent()

        waiting.cancelAndJoin()

        assertTrue(waiting.isCancelled)
        assertFalse(read)
    }

    private fun tokens(ask: () -> Task<String>?): FirebasePushTokens = FirebasePushTokens(ask = ask, drop = { null })

    private fun deleting(drop: () -> Task<Void>?): FirebasePushTokens =
        FirebasePushTokens(ask = { null }, drop = drop).apply { delete() }
}
