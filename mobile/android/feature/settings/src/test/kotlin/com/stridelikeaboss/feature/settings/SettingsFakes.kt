package com.stridelikeaboss.feature.settings

import com.stridelikeaboss.core.data.CachedSettings
import com.stridelikeaboss.core.data.DeviceSession
import com.stridelikeaboss.core.data.NotifyMode
import com.stridelikeaboss.core.data.PushEvent
import com.stridelikeaboss.core.data.PushSettings
import com.stridelikeaboss.core.data.SettingsAccount
import com.stridelikeaboss.core.data.SettingsChange
import com.stridelikeaboss.core.data.SettingsLoad
import com.stridelikeaboss.core.data.SettingsSave
import com.stridelikeaboss.core.data.SettingsSource
import com.stridelikeaboss.core.data.events
import com.stridelikeaboss.core.push.PushRegistration
import java.io.IOException
import java.time.Instant
import java.time.LocalTime
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow

/** The artboard's settings: the four decisions, and quiet hours across midnight in London. */
internal val DECISIONS_ONLY = PushSettings(
    on = NotifyMode.DECISIONS.events,
    quietHoursEnabled = true,
    quietStart = LocalTime.of(22, 0),
    quietEnd = LocalTime.of(7, 0),
    timeZone = "Europe/London"
)

/** Settings that follow neither mode. */
internal val NEITHER_MODE = DECISIONS_ONLY.copy(on = DECISIONS_ONLY.on - PushEvent.CLAIM_EXPIRED + PushEvent.MENTIONED)

/** The artboard's person, whose admin can sign the device out. */
internal val SAM = SettingsAccount(
    name = "Sam Rivera",
    organization = "Northwind",
    device = "Pixel 8",
    signedInAt = Instant.parse("2026-11-11T12:00:00Z"),
    adminCanSignOut = true
)

internal val FETCHED = Instant.parse("2026-12-20T09:30:00Z")
internal val SAVED = Instant.parse("2026-12-20T09:45:00Z")

/** A server holding [held], which saves a change unless [answers] says otherwise; it counts and orders what it is asked. */
internal class FakeSettingsSource(var held: PushSettings = DECISIONS_ONLY) : SettingsSource {
    val connected = MutableStateFlow(true)
    var loads = 0
    val saves = mutableListOf<SettingsChange>()

    /** How many saves are on their way now, and the most there ever were at once. */
    private var underWay = 0
    var mostAtOnce = 0

    /** What a read ends with, and what it waits for when a test wants to act while it is on its way. */
    var loadAnswer: SettingsLoad = SettingsLoad.Loaded
    var loadWaits: CompletableDeferred<Unit>? = null

    /** Whether the last read's settings were shown, as the repository learns it. */
    var shown: Boolean? = null

    /** The answers of the next saves, before any more are accepted. */
    val answers = ArrayDeque<SettingsSave>()
    var saveWaits: CompletableDeferred<Unit>? = null
    var kept: CachedSettings? = null
    var person: SettingsAccount? = SAM
    var keptPerson: SettingsAccount? = null

    override suspend fun load(show: (PushSettings, Instant) -> Boolean): SettingsLoad {
        loads += 1
        val answer = loadAnswer
        val settings = held
        loadWaits?.await()
        if (answer == SettingsLoad.Loaded) shown = show(settings, FETCHED)
        return answer
    }

    override suspend fun cached(): CachedSettings? = kept

    override suspend fun save(change: SettingsChange): SettingsSave {
        saves += change
        underWay += 1
        mostAtOnce = maxOf(mostAtOnce, underWay)
        try {
            saveWaits?.await()
        } finally {
            underWay -= 1
        }
        answers.removeFirstOrNull()?.let { answer -> return answer }
        held = held.with(change)
        return SettingsSave.Saved(held, SAVED)
    }

    override suspend fun account(): SettingsAccount? = person

    override suspend fun cachedAccount(): SettingsAccount? = keptPerson

    override fun online(): Flow<Boolean> = connected
}

/** The push registration and the device's session as a sign-out uses them, writing down each step in [steps]. */
internal class FakeDevice :
    PushRegistration,
    DeviceSession {
    val steps = mutableListOf<String>()

    /** The steps that throw. */
    val failing = mutableSetOf<String>()

    /** Whether the tokens go. */
    var clears = true
    var revokeWaits: CompletableDeferred<Unit>? = null

    private fun step(name: String) {
        steps += name
        if (name in failing) throw IOException(name)
    }

    override suspend fun register() = step("register")

    override fun registerInBackground() = step("register")

    override fun onNewToken(token: String) = step("register")

    override suspend fun unregister() = step("unregister")

    override suspend fun forget() = step("forget")

    override suspend fun finishForgetting(signedOut: suspend () -> Boolean): Boolean {
        step("finish forgetting")
        return true
    }

    override suspend fun revoke() {
        revokeWaits?.await()
        step("revoke")
    }

    override suspend fun wipe() = step("wipe")

    override suspend fun clear(): Boolean {
        step("clear")
        return clears
    }

    companion object {
        val ONLINE_STEPS = listOf("unregister", "revoke", "forget", "wipe", "clear")
        val LOCAL_STEPS = listOf("forget", "wipe", "clear")
    }
}
