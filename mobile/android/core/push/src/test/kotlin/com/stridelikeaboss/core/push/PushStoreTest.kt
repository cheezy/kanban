package com.stridelikeaboss.core.push

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.io.File
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class PushStoreTest {
    @get:Rule
    val folder = TemporaryFolder()

    private val file: File by lazy { File(folder.root, "${PushStore.FOLDER}/${PushStore.FILE_NAME}") }

    private fun TestScope.store(): PushStore = PushStore(pushDataStore(file, backgroundScope))

    @Test
    fun `a new store holds no answer and no digest`() = runTest {
        val store = store()

        assertNull(store.answer())
        assertNull(store.digest())
    }

    @Test
    fun `Turn on is kept`() = runTest {
        val store = store()

        store.record(NotifyAnswer.TURNED_ON)

        assertEquals(NotifyAnswer.TURNED_ON, store.answer())
    }

    @Test
    fun `Not now is kept`() = runTest {
        val store = store()

        store.record(NotifyAnswer.NOT_NOW)

        assertEquals(NotifyAnswer.NOT_NOW, store.answer())
    }

    @Test
    fun `the answer and the digest are read back from the file`() = runTest {
        written(format = 1, "NOT_NOW", "digest-one")

        val store = store()

        assertEquals(NotifyAnswer.NOT_NOW, store.answer())
        assertEquals("digest-one", store.digest())
    }

    @Test
    fun `keeping a digest leaves the answer`() = runTest {
        val store = store()
        store.record(NotifyAnswer.TURNED_ON)

        store.recordDigest("digest-one") { true }

        assertEquals("digest-one", store.digest())
        assertEquals(NotifyAnswer.TURNED_ON, store.answer())
    }

    @Test
    fun `forgetting the digest keeps the answer`() = runTest {
        val store = store()
        store.record(NotifyAnswer.NOT_NOW)
        store.recordDigest("digest-one") { true }

        store.forgetDigest()

        assertNull(store.digest())
        assertEquals(NotifyAnswer.NOT_NOW, store.answer())
    }

    @Test
    fun `forgetting when nothing was sent says no deletion is owed`() = runTest {
        assertFalse(store().forgetDigest())
    }

    @Test
    fun `a digest dropped with no deletion noted owes one`() = runTest {
        val store = store()
        store.recordDigest("digest-one") { true }

        assertTrue(store.forgetDigest())
    }

    @Test
    fun `the deletion a dropped digest owes is still owed at the next forget`() = runTest {
        val store = store()
        store.recordDigest("digest-one") { true }
        store.forgetDigest()

        assertTrue(store.forgetDigest())
    }

    @Test
    fun `a deletion stays owed until it is done`() = runTest {
        val store = store()
        store.oweDeletion()
        assertTrue(store.forgetDigest())
        assertTrue(store.forgetDigest())

        store.deletionDone { true }

        assertFalse(store.forgetDigest())
    }

    @Test
    fun `a deletion of an older token leaves the newer one owed`() = runTest {
        val store = store()
        store.oweDeletion()

        store.deletionDone { false }

        assertTrue(store.forgetDigest())
    }

    @Test
    fun `an owed deletion is read back from the file`() = runTest {
        written(format = 1, "TURNED_ON", "", deletionOwed = true)

        assertTrue(store().forgetDigest())
    }

    @Test
    fun `an owed deletion is written to the file`() = runTest {
        val out = ByteArrayOutputStream()

        PushSerializer.writeTo(StoredPush(deletionOwed = true), out)

        assertTrue(PushSerializer.readFrom(ByteArrayInputStream(out.toByteArray())).deletionOwed)
    }

    @Test
    fun `a record whose session ended writes nothing`() = runTest {
        val store = store()

        store.recordDigest("digest-one") { false }

        assertNull(store.digest())
    }

    @Test
    fun `a damaged file reads as unanswered with no digest`() = runTest {
        file.parentFile?.mkdirs()
        file.writeBytes(byteArrayOf(1, 2, 3))

        val store = store()

        assertNull(store.answer())
        assertNull(store.digest())
    }

    @Test
    fun `a file of an unknown format reads as unanswered`() = runTest {
        written(format = 2, "NOT_NOW", "digest-one")

        assertNull(store().answer())
    }

    @Test
    fun `an answer the app does not know reads as unanswered`() = runTest {
        written(format = 1, "LATER", "digest-one")

        assertNull(store().answer())
    }

    @Test
    fun `a read the disk refuses is a push store failure`() = runTest {
        val store = PushStore(FailingStore(pushDataStore(file, backgroundScope), failRead = true))

        assertEquals("the disk failed", failure { store.answer() }.cause?.message)
    }

    @Test
    fun `a write the disk refuses is a push store failure`() = runTest {
        val store = PushStore(FailingStore(pushDataStore(file, backgroundScope), failWrite = true))

        assertEquals("the disk failed", failure { store.record(NotifyAnswer.NOT_NOW) }.cause?.message)
    }

    @Test
    fun `what is stored prints with no digest`() {
        assertEquals(
            "StoredPush(answer=TURNED_ON, digest=redacted, deletionOwed=false)",
            StoredPush(NotifyAnswer.TURNED_ON, "digest-one").toString()
        )
    }

    private fun written(format: Int, answer: String, digest: String, deletionOwed: Boolean = false) {
        file.parentFile?.mkdirs()
        DataOutputStream(file.outputStream()).use { out ->
            out.writeByte(format)
            out.writeUTF(answer)
            out.writeUTF(digest)
            out.writeBoolean(deletionOwed)
        }
    }

    private suspend fun failure(block: suspend () -> Unit): PushStoreException {
        try {
            block()
        } catch (e: PushStoreException) {
            return e
        }
        throw AssertionError("The push store did not fail")
    }
}
