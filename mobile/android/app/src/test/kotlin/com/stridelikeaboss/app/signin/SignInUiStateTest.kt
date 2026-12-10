package com.stridelikeaboss.app.signin

import com.stridelikeaboss.app.signin.SignInPhase.Access
import com.stridelikeaboss.core.auth.ApprovalUnlock
import com.stridelikeaboss.core.auth.SignInError
import com.stridelikeaboss.core.designsystem.R as DesignR
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SignInUiStateTest {
    private fun state(phase: SignInPhase) = SignInUiState(phase, ApprovalUnlock.DEVICE_CREDENTIAL)

    @Test
    fun `nothing shows in the app's place before the token store answers`() {
        assertFalse(state(SignInPhase.Starting).showsScreen)
    }

    @Test
    fun `a signed-out device shows the screen with its Sign in button`() {
        val state = state(SignInPhase.SignedOut())

        assertTrue(state.showsScreen)
        assertFalse(state.isSigningIn)
        assertFalse(state.isLocked)
    }

    @Test
    fun `an attempt shows the screen as signing in`() {
        val state = state(SignInPhase.SigningIn)

        assertTrue(state.showsScreen)
        assertTrue(state.isSigningIn)
        assertFalse(state.isLocked)
    }

    @Test
    fun `a locked person sees the screen with the panel`() {
        val state = state(SignInPhase.Locked)

        assertTrue(state.showsScreen)
        assertTrue(state.isLocked)
        assertFalse(state.isSigningIn)
    }

    @Test
    fun `a signed-in device shows the app while the plan is asked about`() {
        assertFalse(state(SignInPhase.SignedIn(Access.CHECKING)).showsScreen)
    }

    @Test
    fun `a signed-in device whose plan includes the app shows the app`() {
        assertFalse(state(SignInPhase.SignedIn(Access.UNLOCKED)).showsScreen)
    }

    @Test
    fun `a signed-in device the server could not answer shows the app`() {
        assertFalse(state(SignInPhase.SignedIn(Access.UNKNOWN)).showsScreen)
    }

    @Test
    fun `a device with a strong biometric approves with a fingerprint or face`() {
        val state = SignInUiState(unlock = ApprovalUnlock.BIOMETRIC)

        assertEquals(DesignR.string.sign_in_point_review_biometric, state.reviewPoint)
    }

    @Test
    fun `a device with none approves with its screen lock`() {
        val state = SignInUiState(unlock = ApprovalUnlock.DEVICE_CREDENTIAL)

        assertEquals(DesignR.string.sign_in_point_review_device_credential, state.reviewPoint)
    }

    @Test
    fun `a network error asks to check the connection`() {
        assertEquals(
            DesignR.string.sign_in_network_error,
            state(SignInPhase.SignedOut(SignInError.NETWORK)).problem
        )
    }

    @Test
    fun `a device with no screen lock is told to set one`() {
        assertEquals(
            DesignR.string.sign_in_screen_lock_required,
            state(SignInPhase.SignedOut(SignInError.SCREEN_LOCK_NOT_SET)).problem
        )
    }

    @Test
    fun `a device that still needs a biometric is shown the fingerprint or face point`() {
        val state = SignInUiState(unlock = ApprovalUnlock.BIOMETRIC_MISSING)

        assertEquals(DesignR.string.sign_in_point_review_biometric, state.reviewPoint)
    }

    @Test
    fun `Android 9 or 10 with no biometric is told to add one`() {
        assertEquals(
            DesignR.string.sign_in_biometric_required,
            state(SignInPhase.SignedOut(SignInError.BIOMETRIC_NOT_SET)).problem
        )
    }

    @Test
    fun `a failed attempt says it did not finish`() {
        assertEquals(DesignR.string.sign_in_failed, state(SignInPhase.SignedOut(SignInError.FAILED)).problem)
    }

    @Test
    fun `a cancelled attempt says nothing`() {
        assertNull(state(SignInPhase.SignedOut(SignInError.CANCELLED)).problem)
    }

    @Test
    fun `a device that has not tried says nothing`() {
        assertNull(state(SignInPhase.SignedOut()).problem)
    }

    @Test
    fun `a phase other than signed out has no problem to show`() {
        assertNull(state(SignInPhase.SigningIn).problem)
    }
}
