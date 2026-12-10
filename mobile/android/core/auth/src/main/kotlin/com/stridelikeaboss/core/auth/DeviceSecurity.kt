package com.stridelikeaboss.core.auth

import android.app.KeyguardManager
import android.content.Context
import android.os.Build
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricManager.Authenticators.BIOMETRIC_STRONG

/** What the person will approve with, which the Sign in screen's first point names. */
public enum class ApprovalUnlock {
    /** A fingerprint or a face is set up. */
    BIOMETRIC,

    /** The screen lock alone: a PIN, pattern or password. */
    DEVICE_CREDENTIAL,

    /**
     * Android 9 or 10 with no fingerprint or face set up. Those releases can
     * ask for the person on every use of a key only by a biometric, so the
     * device cannot approve, or sign in, until one is added.
     */
    BIOMETRIC_MISSING
}

/** What the device protects the approval key with. The app's one is [SystemDeviceSecurity]; tests pass a fake. */
public interface DeviceSecurity {
    /** Whether a PIN, pattern or password is set; a swipe is no screen lock. */
    public fun hasScreenLock(): Boolean

    public fun approvalUnlock(): ApprovalUnlock
}

public class SystemDeviceSecurity internal constructor(private val context: Context, private val sdk: Int) :
    DeviceSecurity {
    public constructor(context: Context) : this(context, Build.VERSION.SDK_INT)

    override fun hasScreenLock(): Boolean = context.getSystemService(KeyguardManager::class.java).isDeviceSecure

    override fun approvalUnlock(): ApprovalUnlock {
        val strongBiometric = BiometricManager.from(context).canAuthenticate(BIOMETRIC_STRONG)
        return when {
            strongBiometric == BiometricManager.BIOMETRIC_SUCCESS -> ApprovalUnlock.BIOMETRIC
            sdk < Build.VERSION_CODES.R -> ApprovalUnlock.BIOMETRIC_MISSING
            else -> ApprovalUnlock.DEVICE_CREDENTIAL
        }
    }
}
