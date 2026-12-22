package com.stridelikeaboss.core.push

import com.stridelikeaboss.core.auth.TokenPair
import java.io.IOException
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Test

class PushForgettingSignInStoreTest {
    private val log = mutableListOf<String>()
    private val push = RecordingPush(log)
    private val pair = TokenPair("example-access", "example-refresh")

    @Test
    fun `a sign-in forgets the last token before the pair and registers after it`() = runTest {
        PushForgettingSignInStore(MemorySignInStore(log)) { push }.save(pair)

        assertEquals(listOf("forget", "save", "registerInBackground"), log)
    }

    @Test
    fun `a pair that cannot be saved registers nothing`() {
        val store = PushForgettingSignInStore(MemorySignInStore(log, IOException("the disk failed"))) { push }

        assertThrows(IOException::class.java) { runTest { store.save(pair) } }

        assertEquals(listOf("forget"), log)
    }

    @Test
    fun `signed in is what the store says`() = runTest {
        val store = PushForgettingSignInStore(MemorySignInStore(log, signedIn = flowOf(false))) { push }

        assertFalse(store.signedIn.first())
    }

    @Test
    fun `a store that says signed out forgets the token`() = runTest {
        val store = PushForgettingSignInStore(MemorySignInStore(log, signedIn = flowOf(true, false))) { push }

        assertEquals(listOf(true, false), store.signedIn.toList())
        assertEquals(listOf("forget"), log)
    }

    @Test
    fun `a store that says signed in keeps the token`() = runTest {
        val store = PushForgettingSignInStore(MemorySignInStore(log, signedIn = flowOf(true))) { push }

        assertEquals(listOf(true), store.signedIn.toList())
        assertEquals(emptyList<String>(), log)
    }

    @Test
    fun `a refused refresh forgets the token and no more`() = runTest {
        PushCleanup { push }.clearForSignOut()

        assertEquals(listOf("forget"), log)
    }
}
