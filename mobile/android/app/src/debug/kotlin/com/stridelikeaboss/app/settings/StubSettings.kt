package com.stridelikeaboss.app.settings

import com.stridelikeaboss.core.data.CachedSettings
import com.stridelikeaboss.core.data.DeviceSession
import com.stridelikeaboss.core.data.PushSettings
import com.stridelikeaboss.core.data.SettingsAccount
import com.stridelikeaboss.core.data.SettingsChange
import com.stridelikeaboss.core.data.SettingsLoad
import com.stridelikeaboss.core.data.SettingsSave
import com.stridelikeaboss.core.data.SettingsSource
import com.stridelikeaboss.core.data.toAccount
import com.stridelikeaboss.core.data.toPushSettings
import com.stridelikeaboss.core.network.StrideApi
import java.time.Clock
import java.time.Instant
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flowOf

/**
 * A debug build's settings for a stub sign-in: the shared fixtures' at first,
 * then with each change the person makes until the process ends. Nothing is
 * kept and it is always online, so a stub launch leaves nothing on the device.
 */
internal class StubSettings(private val api: StrideApi, private val clock: Clock) : SettingsSource {
    private var changed: PushSettings? = null

    override suspend fun load(show: (PushSettings, Instant) -> Boolean): SettingsLoad {
        show(settings(), clock.instant())
        return SettingsLoad.Loaded
    }

    override suspend fun cached(): CachedSettings? = null

    override suspend fun save(change: SettingsChange): SettingsSave {
        val saved = settings().with(change)
        changed = saved
        return SettingsSave.Saved(saved, clock.instant())
    }

    override suspend fun account(): SettingsAccount = api.getMe().`data`.toAccount()

    override suspend fun cachedAccount(): SettingsAccount? = null

    override fun online(): Flow<Boolean> = flowOf(true)

    private suspend fun settings(): PushSettings = changed ?: api.getMyNotificationSettings().`data`.toPushSettings()
}

/** The session of a stub sign-in, which [end] ends; the device's own tokens, cache and key stay as they are. */
internal class StubDeviceSession(private val end: () -> Unit) : DeviceSession {
    override suspend fun revoke() = Unit

    override suspend fun wipe() = Unit

    override suspend fun clear(): Boolean {
        end()
        return true
    }
}
