package com.stridelikeaboss.app.review

import androidx.fragment.app.FragmentActivity
import com.stridelikeaboss.core.auth.ApprovalPrompt
import com.stridelikeaboss.core.auth.BiometricPromptUnlocker
import com.stridelikeaboss.core.auth.BiometricUnlocker
import com.stridelikeaboss.core.auth.UnlockResult
import java.security.Signature
import javax.inject.Inject
import javax.inject.Singleton

/**
 * Shows the approval prompt over the activity on screen, which the activity
 * attaches as it is made and detaches as it goes, so the view models never
 * hold an activity. With none attached the unlock ends as a cancel.
 */
@Singleton
internal class ActivityUnlocker internal constructor(private val unlockerFor: (FragmentActivity) -> BiometricUnlocker) :
    BiometricUnlocker {
    @Inject
    constructor() : this(::BiometricPromptUnlocker)

    private var current: FragmentActivity? = null

    fun attach(activity: FragmentActivity) {
        current = activity
    }

    /** Detaches [activity] only while it is the one attached, so a new configuration's activity stays. */
    fun detach(activity: FragmentActivity) {
        if (current === activity) current = null
    }

    override suspend fun unlock(signature: Signature, prompt: ApprovalPrompt): UnlockResult {
        val activity = current ?: return UnlockResult.Cancelled
        return unlockerFor(activity).unlock(signature, prompt)
    }
}
