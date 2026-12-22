package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.apiCall
import com.stridelikeaboss.core.network.generated.models.MeResponse
import com.stridelikeaboss.core.network.generated.models.NotificationSettingsResponse
import java.time.Clock
import java.time.Instant
import java.time.format.DateTimeParseException
import kotlinx.coroutines.flow.Flow

/**
 * The person's settings over `GET` and `PUT /api/me/notification_settings` and
 * their account over `GET /api/me`, with the last answer of each in the cache.
 * No exception of the client's or the cache's reaches a view model.
 */
public class SettingsRepository internal constructor(
    private val api: StrideApi,
    private val cache: Cache,
    private val network: Flow<Boolean>,
    private val clock: Clock
) : SettingsSource {
    override suspend fun load(show: (PushSettings, Instant) -> Boolean): SettingsLoad {
        val epoch = cache.epoch()
        val fetch: Fetch = apiCall(
            call = {
                val response = api.getMyNotificationSettings()
                Fetch.Answer(response, response.`data`.toPushSettings())
            },
            onRefusal = { refusal -> Fetch.Ended(refusal.toLoad()) },
            onFailure = { Fetch.Ended(SettingsLoad.Failed) }
        )
        return when (fetch) {
            is Fetch.Ended -> fetch.load

            is Fetch.Answer -> {
                val fetchedAt = clock.instant()
                if (show(fetch.settings, fetchedAt)) {
                    keep(fetch.response, CacheKey.notificationSettings, epoch, fetchedAt)
                }
                SettingsLoad.Loaded
            }
        }
    }

    override suspend fun cached(): CachedSettings? = readCache(CacheKey.notificationSettings)?.let { kept ->
        try {
            CachedSettings(kept.value.`data`.toPushSettings(), kept.fetchedAt)
        } catch (_: DateTimeParseException) {
            null
        }
    }

    override suspend fun save(change: SettingsChange): SettingsSave {
        val epoch = cache.epoch()
        return apiCall(
            call = {
                val response = api.updateMyNotificationSettings(change.toUpdate())
                val saved = SettingsSave.Saved(response.`data`.toPushSettings(), clock.instant())
                keep(response, CacheKey.notificationSettings, epoch, saved.savedAt)
                saved
            },
            onRefusal = { refusal -> refusal.toSave() },
            onFailure = { SettingsSave.Refused(SaveRefusal.NOT_SAVED) }
        )
    }

    override suspend fun account(): SettingsAccount? {
        val epoch = cache.epoch()
        val response: MeResponse = apiCall({ api.getMe() }) { null } ?: return null
        keep(response, CacheKey.me, epoch, clock.instant())
        return response.`data`.toAccount()
    }

    override suspend fun cachedAccount(): SettingsAccount? = readCache(CacheKey.me)?.value?.`data`?.toAccount()

    override fun online(): Flow<Boolean> = network

    /** A store refused after a wipe, or by a cache that cannot open now, leaves the screen as it is. */
    private suspend fun <T> keep(response: T, key: CacheKey<T>, epoch: CacheEpoch, fetchedAt: Instant) {
        try {
            cache.store(response, key, epoch, fetchedAt)
        } catch (_: CacheException) {
            // The answer is shown; only its offline copy is missing.
        }
    }

    private suspend fun <T> readCache(key: CacheKey<T>): Cached<T>? = try {
        cache.cached(key)
    } catch (_: CacheException) {
        null
    }

    private sealed interface Fetch {
        data class Answer(val response: NotificationSettingsResponse, val settings: PushSettings) : Fetch

        data class Ended(val load: SettingsLoad) : Fetch
    }

    public companion object {
        /** The app's repository over its one API client, cache and network state. */
        public fun create(
            api: StrideApi,
            cache: Cache,
            connectivity: Connectivity,
            clock: Clock = Clock.systemUTC()
        ): SettingsRepository =
            SettingsRepository(api = api, cache = cache, network = connectivity.online, clock = clock)
    }
}
