package com.stridelikeaboss.core.auth

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.StrongBoxUnavailableException
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.KeyPairGeneratorSpi
import java.security.Provider
import java.security.SecureRandom
import java.security.Security
import java.security.spec.AlgorithmParameterSpec
import java.security.spec.ECGenParameterSpec
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class KeystoreKeyGeneratorTest {
    private val keystore = RecordingKeystore()

    @Before
    fun installKeystore() {
        keystore.install()
    }

    @After
    fun removeKeystore() {
        keystore.remove()
    }

    @Test
    fun `a device with StrongBox asks the Keystore for a StrongBox key`() {
        KeystoreKeyGenerator(hasStrongBox = true).generate()

        assertEquals(listOf(true), keystore.strongBoxAsked)
    }

    @Test
    fun `a StrongBox with no room makes the Keystore ask again outside it`() {
        keystore.refuseStrongBox = true

        KeystoreKeyGenerator(hasStrongBox = true).generate()

        assertEquals(listOf(true, false), keystore.strongBoxAsked)
    }

    @Test
    fun `a device without StrongBox asks the Keystore for none`() {
        KeystoreKeyGenerator(hasStrongBox = false).generate()

        assertEquals(listOf(false), keystore.strongBoxAsked)
    }

    /** An `AndroidKeyStore` provider that records each spec it is given; Robolectric has no Keystore. */
    private class RecordingKeystore {
        private val specs = mutableListOf<KeyGenParameterSpec>()
        private var replaced: Provider? = null
        var refuseStrongBox = false

        val strongBoxAsked: List<Boolean> get() = specs.map { it.isStrongBoxBacked }

        private val provider =
            object : Provider(ApprovalKeySpec.PROVIDER, 1.0, "records the specs it is given") {
                init {
                    putService(
                        object : Service(this, "KeyPairGenerator", "EC", Generator::class.java.name, null, null) {
                            override fun newInstance(constructorParameter: Any?): Any = Generator()
                        }
                    )
                }
            }

        fun install() {
            replaced = Security.getProvider(ApprovalKeySpec.PROVIDER)
            Security.removeProvider(ApprovalKeySpec.PROVIDER)
            Security.addProvider(provider)
        }

        fun remove() {
            Security.removeProvider(ApprovalKeySpec.PROVIDER)
            replaced?.let { Security.addProvider(it) }
        }

        private inner class Generator : KeyPairGeneratorSpi() {
            private lateinit var spec: KeyGenParameterSpec

            override fun initialize(keysize: Int, random: SecureRandom?): Unit =
                throw UnsupportedOperationException("the approval key is made from a spec")

            override fun initialize(params: AlgorithmParameterSpec, random: SecureRandom?) {
                spec = params as KeyGenParameterSpec
                specs += spec
            }

            override fun generateKeyPair(): KeyPair {
                if (refuseStrongBox && spec.isStrongBoxBacked) throw StrongBoxUnavailableException()
                val pairs = KeyPairGenerator.getInstance("EC")
                pairs.initialize(ECGenParameterSpec("secp256r1"))
                return pairs.generateKeyPair()
            }
        }
    }
}
