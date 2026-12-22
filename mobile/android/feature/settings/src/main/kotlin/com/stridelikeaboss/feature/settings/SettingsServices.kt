package com.stridelikeaboss.feature.settings

import com.stridelikeaboss.core.data.SettingsSource
import kotlinx.coroutines.CoroutineDispatcher

/** What Settings runs on: the app's real parts, or a debug build's stub. */
public class SettingsServices(
    internal val source: SettingsSource,
    internal val signOut: DeviceSignOut,
    /** The device's zone as an IANA name, read at each use, since the person can travel. */
    internal val deviceZone: () -> String,
    /** Where the time zones are named and searched, off the main thread. */
    zoneDispatcher: CoroutineDispatcher
) {
    internal val zones = ZoneList(zoneDispatcher)
}
