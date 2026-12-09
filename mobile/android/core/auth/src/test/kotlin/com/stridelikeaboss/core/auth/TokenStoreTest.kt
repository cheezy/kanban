package com.stridelikeaboss.core.auth

import java.io.File
import java.io.IOException
import java.security.GeneralSecurityException
import javax.crypto.AEADBadTagException
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

@OptIn(SessionWriter::class)
class TokenStoreTest {
    @get:Rule
    val folder = TemporaryFolder()

    private val first = TokenPair(accessToken = "access-one", refreshToken = "refresh-one")
    private val second = TokenPair(accessToken = "access-two", refreshToken = "refresh-two")
    private val third = TokenPair(accessToken = "access-three", refreshToken = "refresh-three")

    private val file: File by lazy { File(folder.root, "${TokenStore.FOLDER}/${TokenStore.FILE_NAME}") }

    private fun TestScope.store(cipher: TokenCipher = FakeCipher()) =
        TokenStore(tokenDataStore(file, cipher, backgroundScope))

    @Test
    fun `saves and reads a token pair`() = runTest {
        val store = store()

        store.save(first)

        assertEquals(first, store.read())
    }

    @Test
    fun `rotating replaces both tokens`() = runTest {
        val store = store()
        store.save(first)

        assertTrue(store.rotate(previous = first, next = second))

        assertEquals(second, store.read())
    }

    @Test
    fun `a rotation from a pair no longer stored changes nothing`() = runTest {
        val store = store()
        store.save(first)
        store.rotate(previous = first, next = second)

        assertFalse(store.rotate(previous = first, next = third))

        assertEquals(second, store.read())
    }

    @Test
    fun `a rotation after a clear does not bring a pair back`() = runTest {
        val store = store()
        store.save(first)
        store.clear()

        assertFalse(store.rotate(previous = first, next = second))

        assertNull(store.read())
    }

    @Test
    fun `clear removes every token`() = runTest {
        val store = store()
        store.save(first)

        store.clear()

        assertNull(store.read())
        assertFalse(store.signedIn.first())
        assertEquals("the file holds no bytes", 0L, file.length())
    }

    @Test
    fun `reading with nothing stored returns null`() = runTest {
        val store = store()

        assertNull(store.read())
        assertFalse(store.signedIn.first())
        assertFalse("reading writes no file", file.exists())
    }

    @Test
    fun `concurrent rotate calls leave one consistent pair`() = runTest {
        val store = store()
        store.save(first)

        val results = listOf(second, third)
            .map { next -> async { next to store.rotate(previous = first, next = next) } }
            .awaitAll()

        val winners = results.filter { it.second }.map { it.first }
        assertEquals("exactly one rotation wins", 1, winners.size)
        assertEquals(winners.single(), store.read())
    }

    @Test
    fun `a store that can't be decrypted is cleared and reads as signed out`() = runTest {
        file.parentFile!!.mkdirs()
        file.writeBytes(byteArrayOf(1, 2, 3, 4, 5, 6, 7, 8))
        val store = store()

        assertNull(store.read())
        assertFalse(store.signedIn.first())
        assertEquals("the undecryptable bytes are gone", 0L, file.length())
    }

    @Test
    fun `a store that decrypts to an unknown format is cleared and reads as signed out`() = runTest {
        file.parentFile!!.mkdirs()
        file.writeBytes(FakeCipher().encrypt(byteArrayOf(9) + WELL_FORMED_BODY))
        val store = store()

        assertNull(store.read())
        assertEquals(0L, file.length())
    }

    @Test
    fun `a store with bytes after the pair is cleared and reads as signed out`() = runTest {
        file.parentFile!!.mkdirs()
        file.writeBytes(FakeCipher().encrypt(byteArrayOf(1) + WELL_FORMED_BODY + byteArrayOf(0)))
        val store = store()

        assertNull(store.read())
        assertEquals(0L, file.length())
    }

    @Test
    fun `a pair from another store whose key is gone reads as signed out`() = runTest {
        file.parentFile!!.mkdirs()
        file.writeBytes(FakeCipher().encrypt(byteArrayOf(1) + WELL_FORMED_BODY))
        val store = store(FakeCipher(keyLost = true))

        assertNull(store.read())
        assertEquals(0L, file.length())
    }

    @Test
    fun `the file holds only the cipher's output`() = runTest {
        val cipher = FakeCipher()
        val store = store(cipher)

        store.save(first)

        val stored = file.readBytes()
        assertArrayEquals(FakeCipher.MARKER, stored.copyOfRange(0, FakeCipher.MARKER.size))
        val text = String(stored, Charsets.ISO_8859_1)
        assertFalse("no access token in the clear", text.contains(first.accessToken))
        assertFalse("no refresh token in the clear", text.contains(first.refreshToken))
    }

    @Test
    fun `a cipher that can't encrypt fails the save and keeps the stored pair`() = runTest {
        val cipher = FakeCipher()
        val store = store(cipher)
        store.save(first)
        cipher.refuseEncrypt = true

        try {
            store.save(second)
            fail("the save should fail")
        } catch (e: TokenStoreException) {
            assertTrue(e.cause is GeneralSecurityException)
        }

        assertEquals(first, store.read())
    }

    @Test
    fun `a Keystore that refuses for now keeps the stored pair for the next read`() = runTest {
        file.parentFile!!.mkdirs()
        val sealed = FakeCipher().encrypt(byteArrayOf(1) + WELL_FORMED_BODY)
        file.writeBytes(sealed)
        val cipher = FakeCipher().apply { unavailable = true }
        val store = store(cipher)

        val failure = storeFailure { store.read() }

        assertTrue(failure.cause is IOException)
        assertArrayEquals("the stored bytes stay", sealed, file.readBytes())
        cipher.unavailable = false
        assertEquals(TokenPair(accessToken = "a", refreshToken = "b"), store.read())
    }

    @Test
    fun `a clear while the Keystore refuses fails and keeps the tokens until it is retried`() = runTest {
        file.parentFile!!.mkdirs()
        val sealed = FakeCipher().encrypt(byteArrayOf(1) + WELL_FORMED_BODY)
        file.writeBytes(sealed)
        val cipher = FakeCipher().apply { unavailable = true }
        val store = store(cipher)

        val failure = storeFailure { store.clear() }

        assertTrue(failure.cause is IOException)
        assertArrayEquals("the stored bytes stay", sealed, file.readBytes())
        cipher.unavailable = false
        store.clear()
        assertNull(store.read())
    }

    @Test
    fun `signedIn fails rather than report a sign-out when the store can't be read`() = runTest {
        file.parentFile!!.mkdirs()
        file.writeBytes(FakeCipher().encrypt(byteArrayOf(1) + WELL_FORMED_BODY))
        val cipher = FakeCipher().apply { unavailable = true }
        val store = store(cipher)

        val failure = storeFailure { store.signedIn.first() }

        assertTrue(failure.cause is IOException)
        cipher.unavailable = false
        assertTrue("collecting again reads the file again", store.signedIn.first())
    }

    @Test
    fun `a disk error fails the read with TokenStoreException`() = runTest {
        file.mkdirs()
        val store = store()

        val failure = storeFailure { store.read() }

        assertTrue(failure.cause is IOException)
    }

    @Test
    fun `a disk error fails the save with TokenStoreException`() = runTest {
        file.mkdirs()
        val store = store()

        val failure = storeFailure { store.save(first) }

        assertTrue(failure.cause is IOException)
    }

    private suspend fun storeFailure(block: suspend () -> Unit): TokenStoreException {
        try {
            block()
        } catch (e: TokenStoreException) {
            return e
        }
        throw AssertionError("expected a TokenStoreException")
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    @Test
    fun `signedIn announces each change`() = runTest {
        val store = store()
        val seen = mutableListOf<Boolean>()
        backgroundScope.launch { store.signedIn.toList(seen) }
        runCurrent()

        store.save(first)
        runCurrent()
        store.rotate(previous = first, next = second)
        runCurrent()
        store.clear()
        runCurrent()

        assertEquals(listOf(false, true, false), seen)
    }

    @Test
    fun `a pair prints no token`() {
        assertEquals("TokenPair(redacted)", first.toString())
    }

    /** XOR behind a marker: reversible, and never the plaintext's bytes. */
    private class FakeCipher(private val keyLost: Boolean = false) : TokenCipher {
        var refuseEncrypt = false
        var unavailable = false

        override fun encrypt(plaintext: ByteArray): ByteArray {
            if (refuseEncrypt) throw GeneralSecurityException("Keystore error")
            return MARKER + plaintext.map { (it.toInt() xor MASK).toByte() }
        }

        override fun decrypt(ciphertext: ByteArray): ByteArray {
            if (unavailable) throw IOException("The Keystore refused")
            val marked = ciphertext.size >= MARKER.size && ciphertext.copyOfRange(0, MARKER.size).contentEquals(MARKER)
            if (keyLost || !marked) throw AEADBadTagException("can't decrypt")
            return ciphertext.copyOfRange(MARKER.size, ciphertext.size).map {
                (it.toInt() xor MASK).toByte()
            }.toByteArray()
        }

        companion object {
            val MARKER = byteArrayOf(0x53, 0x54, 0x52, 0x44)
            const val MASK = 0x5A
        }
    }

    private companion object {
        /** Two writeUTF strings, "a" and "b": a pair once a known format byte is in front. */
        val WELL_FORMED_BODY = byteArrayOf(0, 1, 'a'.code.toByte(), 0, 1, 'b'.code.toByte())
    }
}
