package com.stridelikeaboss.app.review

import androidx.fragment.app.FragmentActivity
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.auth.ApprovalPrompt
import com.stridelikeaboss.core.auth.BiometricUnlocker
import com.stridelikeaboss.core.auth.UnlockResult
import java.security.Signature
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric

/** Which activity shows the approval prompt, and what happens with none on screen. */
@RunWith(AndroidJUnit4::class)
class ActivityUnlockerTest {
    private val asked = mutableListOf<FragmentActivity>()
    private val unlocker = ActivityUnlocker { activity ->
        BiometricUnlocker { signature, _ ->
            asked += activity
            UnlockResult.Unlocked(signature)
        }
    }

    @Test
    fun `with no activity attached the unlock ends as a cancel`() = runTest {
        assertEquals(UnlockResult.Cancelled, unlocker.unlock(SIGNATURE, PROMPT))
        assertEquals(emptyList<FragmentActivity>(), asked)
    }

    @Test
    fun `the prompt shows over the activity attached`() = runTest {
        val activity = activity()
        unlocker.attach(activity)

        val result = unlocker.unlock(SIGNATURE, PROMPT)

        assertSame(SIGNATURE, (result as UnlockResult.Unlocked).signature)
        assertEquals(listOf(activity), asked)
    }

    @Test
    fun `the old activity going after a rotation keeps the new one attached`() = runTest {
        val old = activity()
        val new = activity()
        unlocker.attach(old)
        unlocker.attach(new)

        unlocker.detach(old)
        unlocker.unlock(SIGNATURE, PROMPT)

        assertEquals(listOf(new), asked)
    }

    @Test
    fun `the attached activity going ends the next unlock as a cancel`() = runTest {
        val activity = activity()
        unlocker.attach(activity)

        unlocker.detach(activity)

        assertEquals(UnlockResult.Cancelled, unlocker.unlock(SIGNATURE, PROMPT))
    }

    private fun activity(): FragmentActivity = Robolectric.buildActivity(FragmentActivity::class.java).get()

    private companion object {
        val SIGNATURE: Signature = Signature.getInstance("SHA256withECDSA")
        val PROMPT = ApprovalPrompt(title = "Approve W2701", subtitle = null, description = null, cancel = "Cancel")
    }
}
