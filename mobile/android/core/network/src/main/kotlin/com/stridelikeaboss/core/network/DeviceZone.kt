package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.network.generated.models.UserDeviceUpdate
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/**
 * Tells the server this device's time zone, which a target's status is read
 * in: at the first [tell], and again when [zone] changed since. A refused or
 * failed request is sent again the next time.
 */
public class DeviceZone(private val api: StrideApi, private val zone: () -> String) {
    private val telling = Mutex()
    private var told: String? = null

    public suspend fun tell(): Unit = telling.withLock {
        val current = zone()
        if (current == told) return
        if (put(current)) told = current
    }

    private suspend fun put(current: String): Boolean = apiCall({
        api.updateCurrentDevice(UserDeviceUpdate(timeZone = current))
        true
    }) { false }
}
