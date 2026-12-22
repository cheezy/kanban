package com.stridelikeaboss.core.data

import java.time.Instant
import kotlinx.coroutines.flow.Flow

/** What the Settings screen reads and saves; [SettingsRepository] is the app's, and tests pass a fake. */
public interface SettingsSource {
    /**
     * Fetches the settings and hands them to [show], which says whether the
     * screen showed them; only an answer it showed is cached.
     */
    public suspend fun load(show: (PushSettings, Instant) -> Boolean): SettingsLoad

    /** What the cache kept, or null when it holds nothing it can read. */
    public suspend fun cached(): CachedSettings?

    /** Saves [change] alone; the answer is the whole settings, cached as they come. */
    public suspend fun save(change: SettingsChange): SettingsSave

    /** Who is signed in, from the server; null when it gave no answer the app can use. */
    public suspend fun account(): SettingsAccount?

    /** Who the cache says is signed in, or null when it holds nothing it can read. */
    public suspend fun cachedAccount(): SettingsAccount?

    /** Whether the device has a network now, then its changes. */
    public fun online(): Flow<Boolean>
}

/** The settings the cache kept and when they were fetched. */
public data class CachedSettings(val settings: PushSettings, val fetchedAt: Instant)

/** How a [SettingsSource.load] ended. */
public sealed interface SettingsLoad {
    /** The server answered, and the answer went to `show`. */
    public data object Loaded : SettingsLoad

    /** The person's plan does not include the app. */
    public data object PlanRequired : SettingsLoad

    /** No answer the screen can use came. */
    public data object Failed : SettingsLoad
}

/** How a [SettingsSource.save] ended. */
public sealed interface SettingsSave {
    /** The server holds [settings] now. */
    public data class Saved(val settings: PushSettings, val savedAt: Instant) : SettingsSave

    /** The person's plan does not include the app. */
    public data object PlanRequired : SettingsSave

    /** Nothing changed on the server, as far as the app can tell. */
    public data class Refused(val reason: SaveRefusal) : SettingsSave
}

/** Why a change was not saved. */
public enum class SaveRefusal {
    /** The quiet hours would start when they end. */
    SAME_TIME,

    /** The server does not know the time zone. */
    ZONE_UNKNOWN,

    /** No answer came, or a refusal the person cannot act on. */
    NOT_SAVED
}
