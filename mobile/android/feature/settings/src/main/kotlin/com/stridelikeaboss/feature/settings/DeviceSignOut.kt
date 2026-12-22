package com.stridelikeaboss.feature.settings

import com.stridelikeaboss.core.data.DeviceSession
import com.stridelikeaboss.core.push.PushRegistration

/**
 * Sign out of this device. The server's part comes first, while the device's
 * token still works, and is skipped offline, where it would only wait. What
 * the device keeps goes whatever the server answered, the tokens last, since
 * their going is what takes the app to Sign in.
 */
public class DeviceSignOut(private val push: PushRegistration, private val device: DeviceSession) {
    /** Whether the tokens are gone; false leaves the device signed in, for the person to try again. */
    internal suspend fun run(online: Boolean): Boolean {
        if (online) {
            step { push.unregister() }
            step { device.revoke() }
        }
        step { push.forget() }
        step { device.wipe() }
        var cleared = false
        step { cleared = device.clear() }
        return cleared
    }

    private suspend fun step(run: suspend () -> Unit) {
        try {
            run()
        } catch (_: Exception) {
            // The steps after it still run. A CancellationException is the step's
            // own, since the caller runs the sign-out NonCancellable.
        }
    }
}
