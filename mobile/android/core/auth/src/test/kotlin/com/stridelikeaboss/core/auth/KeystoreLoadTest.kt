package com.stridelikeaboss.core.auth

import java.io.IOException
import java.security.KeyStoreException
import java.security.NoSuchAlgorithmException
import java.security.cert.CertificateException
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/** A Keystore that can't be loaded is "not now", never "for good". */
@RunWith(Parameterized::class)
class KeystoreLoadTest(private val name: String, private val failure: Exception) {
    @Test
    fun `a failed load is an IOException`() {
        val thrown = assertThrows(name, IOException::class.java) { loadKeyStore { throw failure } }

        assertSame(name, failure, thrown.cause)
    }

    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun cases(): List<Array<Any>> = listOf(
            arrayOf("no AndroidKeyStore provider", KeyStoreException("AndroidKeyStore not found")),
            arrayOf("a load without its algorithm", NoSuchAlgorithmException("load")),
            arrayOf("a load with a certificate error", CertificateException("load"))
        )
    }
}
