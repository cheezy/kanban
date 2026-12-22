package com.stridelikeaboss.core.push

import androidx.datastore.core.CorruptionException
import androidx.datastore.core.Serializer
import java.io.ByteArrayInputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream

/**
 * What the push store holds: the prompt's answer, the digest of the token the
 * server has, never the token, and whether a token that may have been sent is
 * still to be deleted at the end of the session.
 */
internal data class StoredPush(
    val answer: NotifyAnswer? = null,
    val digest: String? = null,
    val deletionOwed: Boolean = false
) {
    override fun toString(): String = "StoredPush(answer=$answer, digest=redacted, deletionOwed=$deletionOwed)"
}

/** Writes a [StoredPush] as two texts, empty when there is none, and a flag; a file it cannot parse is damaged. */
internal object PushSerializer : Serializer<StoredPush> {
    private const val FORMAT = 1

    override val defaultValue: StoredPush = StoredPush()

    override suspend fun readFrom(input: InputStream): StoredPush {
        val stored = input.readBytes()
        return try {
            decode(stored)
        } catch (e: IOException) {
            throw CorruptionException("The push store can't be parsed", e)
        }
    }

    override suspend fun writeTo(t: StoredPush, output: OutputStream) {
        val out = DataOutputStream(output)
        out.writeByte(FORMAT)
        out.writeUTF(t.answer?.name.orEmpty())
        out.writeUTF(t.digest.orEmpty())
        out.writeBoolean(t.deletionOwed)
        out.flush()
    }

    private fun decode(stored: ByteArray): StoredPush = DataInputStream(ByteArrayInputStream(stored)).use { input ->
        val format = input.readUnsignedByte()
        if (format != FORMAT) throw IOException("Unknown push store format $format")
        val answer = input.readUTF()
        val digest = input.readUTF()
        StoredPush(answer.ifEmpty { null }?.let(::answerNamed), digest.ifEmpty { null }, input.readBoolean())
    }

    private fun answerNamed(name: String): NotifyAnswer =
        NotifyAnswer.entries.firstOrNull { it.name == name } ?: throw IOException("Unknown answer in the push store")
}
