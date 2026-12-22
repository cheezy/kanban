package com.stridelikeaboss.core.auth

import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.security.keystore.StrongBoxUnavailableException
import java.security.GeneralSecurityException
import java.security.KeyPairGenerator
import java.security.ProviderException
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec
import java.security.spec.ECPoint
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.withContext

/**
 * Makes the approval key in the Android Keystore (design §6.6, §13): P-256,
 * for signing only, never exportable, and usable only when the person
 * unlocks it for that use with a fingerprint, a face or the screen lock, as
 * [ApprovalKeySpec] sets for the device's Android release. A device that
 * cannot hold such a key is turned away before any key is made. Each sign-in
 * makes a new key under the one alias, so the server's public key is always
 * the stored key's.
 */
public class KeystoreApprovalKeyMaker internal constructor(
    private val security: DeviceSecurity,
    internal val generator: ApprovalKeyGenerator,
    private val dispatcher: CoroutineDispatcher
) : ApprovalKeyMaker {
    /** [dispatcher] runs the Keystore call, which blocks. */
    public constructor(context: Context, dispatcher: CoroutineDispatcher) :
        this(
            SystemDeviceSecurity(context),
            KeystoreKeyGenerator(context.packageManager.hasSystemFeature(PackageManager.FEATURE_STRONGBOX_KEYSTORE)),
            dispatcher
        )

    override suspend fun makeKey(): ApprovalKey {
        refusal()?.let { throw SignInException(it) }
        val point =
            try {
                withContext(dispatcher) { generator.generate() }
            } catch (_: GeneralSecurityException) {
                // The Keystore refuses a key that needs the person when the
                // screen lock or the biometric was removed after the check above.
                throw SignInException(refusal() ?: SignInError.FAILED)
            } catch (_: ProviderException) {
                throw SignInException(SignInError.FAILED)
            }
        return ApprovalKey(ApprovalPublicKey.encode(point))
    }

    /** Why this device cannot hold a key that asks for the person on every use; null when it can. */
    private fun refusal(): SignInError? = when {
        !security.hasScreenLock() -> SignInError.SCREEN_LOCK_NOT_SET
        security.approvalUnlock() == ApprovalUnlock.BIOMETRIC_MISSING -> SignInError.BIOMETRIC_NOT_SET
        else -> null
    }
}

/** Generates the key pair and gives its public point; the Keystore in the app, a fake in JVM tests. */
internal fun interface ApprovalKeyGenerator {
    /** Fails with a `GeneralSecurityException` or a `ProviderException` when the Keystore refuses. */
    fun generate(): ECPoint
}

internal class KeystoreKeyGenerator(internal val hasStrongBox: Boolean) : ApprovalKeyGenerator {
    override fun generate(): ECPoint = inStrongBoxIfAny(hasStrongBox) { strongBox ->
        val pairs = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, ApprovalKeySpec.PROVIDER)
        pairs.initialize(ApprovalKeySpec.of(Build.VERSION.SDK_INT, strongBox))
        (pairs.generateKeyPair().public as ECPublicKey).w
    }
}

/**
 * Makes the key in StrongBox on a device that has it, and in the TEE when
 * StrongBox has no room for it; [generate] sets the same per-use
 * authentication either way, so no fallback makes a key that signs unasked.
 */
internal fun inStrongBoxIfAny(hasStrongBox: Boolean, generate: (strongBox: Boolean) -> ECPoint): ECPoint {
    if (!hasStrongBox) return generate(false)
    return try {
        generate(true)
    } catch (_: StrongBoxUnavailableException) {
        generate(false)
    }
}

internal object ApprovalKeySpec {
    const val PROVIDER = "AndroidKeyStore"
    const val ALIAS = "stride.approval"

    /**
     * From Android 11 the key asks for the person on every use, by a strong
     * biometric or the screen lock, and Android invalidates it on a new
     * biometric enrolment only when no screen lock can unlock it. Android 9
     * and 10 can ask on every use only for a biometric: the key there asks
     * for one each time, a new enrolment invalidates it, and the Keystore
     * refuses to make it on a device with none, which
     * [KeystoreApprovalKeyMaker] turns away first. No key gets a time window
     * in which it signs unasked.
     */
    fun of(sdk: Int, strongBox: Boolean = false): KeyGenParameterSpec {
        val spec =
            KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_SIGN)
                .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
                .setDigests(KeyProperties.DIGEST_SHA256)
                .setUserAuthenticationRequired(true)
                .setInvalidatedByBiometricEnrollment(true)
                .setIsStrongBoxBacked(strongBox)
        if (sdk >= Build.VERSION_CODES.R) {
            // Lint cannot see that sdk is the device's own release, which generate() passes.
            //noinspection NewApi
            spec.setUserAuthenticationParameters(
                0,
                KeyProperties.AUTH_BIOMETRIC_STRONG or KeyProperties.AUTH_DEVICE_CREDENTIAL
            )
        }
        return spec.build()
    }
}
