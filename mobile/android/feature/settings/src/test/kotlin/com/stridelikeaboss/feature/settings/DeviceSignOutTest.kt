package com.stridelikeaboss.feature.settings

import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The sign-out's steps when one of them fails. */
class DeviceSignOutTest {
    private val device = FakeDevice()
    private val signOut = DeviceSignOut(device, device)

    @Test
    fun `an unregister that fails stops no step after it`() = runTest {
        device.failing += "unregister"

        assertTrue(signOut.run(online = true))
        assertEquals(FakeDevice.ONLINE_STEPS, device.steps)
    }

    @Test
    fun `a push token that cannot be deleted stops no step after it`() = runTest {
        device.failing += "forget"

        assertTrue(signOut.run(online = false))
        assertEquals(FakeDevice.LOCAL_STEPS, device.steps)
    }

    @Test
    fun `a cache that cannot be wiped still leaves the tokens cleared`() = runTest {
        device.failing += "wipe"

        assertTrue(signOut.run(online = false))
        assertEquals(FakeDevice.LOCAL_STEPS, device.steps)
    }

    @Test
    fun `tokens that would not go are said to be there`() = runTest {
        device.clears = false

        assertFalse(signOut.run(online = false))
    }

    @Test
    fun `a clear that throws is a clear that failed`() = runTest {
        device.failing += "clear"

        assertFalse(signOut.run(online = false))
    }

    @Test
    fun `everything failing still tries every step`() = runTest {
        device.failing += FakeDevice.ONLINE_STEPS

        assertFalse(signOut.run(online = true))
        assertEquals(FakeDevice.ONLINE_STEPS, device.steps)
    }
}
