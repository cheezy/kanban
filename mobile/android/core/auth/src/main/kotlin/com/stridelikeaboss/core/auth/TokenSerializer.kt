package com.stridelikeaboss.core.auth

import androidx.datastore.core.CorruptionException
import androidx.datastore.core.Serializer
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.security.GeneralSecurityException

/** What the token store holds: a pair, or nothing when signed out. */
internal data class StoredTokens(val pair: TokenPair?)

/**
 * Writes the pair to the file only as the cipher's output, and an empty file
 * when signed out. A file it can't decrypt or parse is a [CorruptionException],
 * which the store's corruption handler answers by clearing it.
 */
internal class TokenSerializer(private val cipher: TokenCipher) : Serializer<StoredTokens> {
    override val defaultValue: StoredTokens = StoredTokens(null)

    override suspend fun readFrom(input: InputStream): StoredTokens {
        val stored = input.readBytes()
        if (stored.isEmpty()) return defaultValue
        // Only a failure for good clears the store. The cipher's IOException,
        // the Keystore refusing for now, fails this read and keeps the file.
        val plaintext = try {
            cipher.decrypt(stored)
        } catch (e: GeneralSecurityException) {
            throw CorruptionException("The token store can't be decrypted", e)
        }
        return try {
            StoredTokens(decode(plaintext))
        } catch (e: IOException) {
            throw CorruptionException("The token store can't be parsed", e)
        }
    }

    override suspend fun writeTo(t: StoredTokens, output: OutputStream) {
        val pair = t.pair ?: return
        output.write(cipher.encrypt(encode(pair)))
    }

    private fun encode(pair: TokenPair): ByteArray {
        val bytes = ByteArrayOutputStream()
        DataOutputStream(bytes).use { out ->
            out.writeByte(FORMAT)
            out.writeUTF(pair.accessToken)
            out.writeUTF(pair.refreshToken)
        }
        return bytes.toByteArray()
    }

    private fun decode(plaintext: ByteArray): TokenPair =
        DataInputStream(ByteArrayInputStream(plaintext)).use { input ->
            val format = input.readUnsignedByte()
            if (format != FORMAT) throw IOException("Unknown token store format $format")
            val pair = TokenPair(accessToken = input.readUTF(), refreshToken = input.readUTF())
            if (input.available() > 0) throw IOException("Trailing bytes in the token store")
            pair
        }

    private companion object {
        const val FORMAT = 1
    }
}
