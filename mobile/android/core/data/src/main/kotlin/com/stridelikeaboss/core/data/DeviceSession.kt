package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.auth.SessionClear
import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.apiCall

/** The session's parts a sign-out ends, on the server and here; [StoredDeviceSession] is the app's. */
public interface DeviceSession {
    /** Revokes this device on the server. A server that gives no answer stops nothing here. */
    public suspend fun revoke()

    /** Empties the cache; one that cannot open now is wiped again when the app reads signed out. */
    public suspend fun wipe()

    /** Whether the tokens are gone, with the approval key before them; false leaves the device signed in. */
    public suspend fun clear(): Boolean
}

/** [DeviceSession] over the app's one client, cache and token store. */
public class StoredDeviceSession(
    private val api: StrideApi,
    private val cache: Cache,
    private val session: SessionClear
) : DeviceSession {
    override suspend fun revoke() {
        apiCall({ api.signOutCurrentDevice() }) { }
    }

    override suspend fun wipe() {
        try {
            cache.wipe()
        } catch (_: CacheException) {
            // The wipe owes a scrub, which the next read of signed out does.
        }
    }

    override suspend fun clear(): Boolean = session.clear()
}
