package com.stridelikeaboss.core.auth

import android.os.Build
import android.os.Looper
import androidx.fragment.app.FragmentActivity
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.security.Signature
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.Shadows.shadowOf

@RunWith(AndroidJUnit4::class)
class BiometricPromptUnlockerTest {
    @Test
    fun `a stopped activity ends the prompt as a cancel`() = runTest {
        val activity = Robolectric.buildActivity(FragmentActivity::class.java).setup().pause().stop().get()

        val unlock = unlockOn(activity)

        assertTrue("the unlock ended", unlock.isCompleted)
        assertEquals(UnlockResult.Cancelled, unlock.await())
    }

    @Test
    fun `a destroyed activity ends the prompt as a cancel`() = runTest {
        val activity = Robolectric.buildActivity(FragmentActivity::class.java).setup().pause().stop().destroy().get()

        val unlock = unlockOn(activity)

        assertTrue("the unlock ended", unlock.isCompleted)
        assertEquals(UnlockResult.Cancelled, unlock.await())
    }

    @Test
    fun `a paused activity that is still started shows the prompt`() = runTest {
        val activity = Robolectric.buildActivity(FragmentActivity::class.java).setup().pause().get()

        val unlock = unlockOn(activity)

        assertNotEquals("a paused activity cancelled the prompt", UnlockResult.Cancelled, unlock.completedOrNull())
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    private fun Deferred<UnlockResult>.completedOrNull(): UnlockResult? = if (isCompleted) getCompleted() else null

    private fun TestScope.unlockOn(activity: FragmentActivity): Deferred<UnlockResult> {
        val unlocker = BiometricPromptUnlocker(activity, Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
        val unlock = backgroundScope.async { unlocker.unlock(Signature.getInstance("SHA256withECDSA"), PROMPT) }
        runCurrent()
        shadowOf(Looper.getMainLooper()).idle()
        runCurrent()
        return unlock
    }

    private companion object {
        val PROMPT = ApprovalPrompt(title = "Approve W2701", subtitle = null, description = null, cancel = "Cancel")
    }
}
