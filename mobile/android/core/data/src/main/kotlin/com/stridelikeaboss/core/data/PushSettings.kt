package com.stridelikeaboss.core.data

import java.time.Instant
import java.time.LocalTime

/** An event that can send a push, by its name on the server; a decision's blocks work until someone acts. */
public enum class PushEvent(internal val wire: String, public val isDecision: Boolean) {
    REVIEW_REQUESTED("review_requested", isDecision = true),
    TASK_RELEASED("task_unclaimed", isDecision = true),
    CLAIM_EXPIRED("claim_expired", isDecision = true),
    GOAL_HOOK_FAILED("after_goal_failed", isDecision = true),
    REVIEW_RECORDED("task_reviewed", isDecision = false),
    GOAL_COMPLETED("goal_completed", isDecision = false),
    TARGET_STATUS_CHANGED("target_status_changed", isDecision = false),
    MENTIONED("mentioned", isDecision = false),
    AGENT_WAITING("agent_waiting", isDecision = false)
}

/** The events a mode turns on; it turns the others off (design section 7.9). */
public val NotifyMode.events: Set<PushEvent>
    get() = when (this) {
        NotifyMode.DECISIONS -> PushEvent.entries.filter { event -> event.isDecision }.toSet()
        NotifyMode.EVERY -> PushEvent.entries.toSet()
    }

/**
 * The person's push settings with their switches. The quiet hours are clock
 * times in [timeZone], an IANA name that is null until the server is given
 * one, and never the phone's own.
 */
public data class PushSettings(
    val on: Set<PushEvent>,
    val quietHoursEnabled: Boolean,
    val quietStart: LocalTime,
    val quietEnd: LocalTime,
    val timeZone: String?
) {
    /** The mode the switches follow, or null when the person set them otherwise. */
    val mode: NotifyMode? get() = NotifyMode.entries.firstOrNull { mode -> mode.events == on }

    /** The settings as [change] makes them. */
    public fun with(change: SettingsChange): PushSettings = when (change) {
        is SettingsChange.Mode -> copy(on = change.mode.events)
        is SettingsChange.Event -> copy(on = if (change.on) on + change.event else on - change.event)
        is SettingsChange.QuietHours -> copy(quietHoursEnabled = change.on, timeZone = change.zone ?: timeZone)
        is SettingsChange.Start -> copy(quietStart = change.time)
        is SettingsChange.End -> copy(quietEnd = change.time)
        is SettingsChange.Zone -> copy(timeZone = change.id)
    }
}

/** One change the person makes in Settings, saved by itself. */
public sealed interface SettingsChange {
    /** Sets the nine switches at once. */
    public data class Mode(val mode: NotifyMode) : SettingsChange

    public data class Event(val event: PushEvent, val on: Boolean) : SettingsChange

    /** [zone] is the device's, given only while the server holds none; null leaves the server's as it is. */
    public data class QuietHours(val on: Boolean, val zone: String?) : SettingsChange

    public data class Start(val time: LocalTime) : SettingsChange

    public data class End(val time: LocalTime) : SettingsChange

    public data class Zone(val id: String) : SettingsChange
}

/** Who is signed in on this device, and since when. */
public data class SettingsAccount(
    val name: String,
    /** Null for a person outside an Organization. */
    val organization: String?,
    /** The device's model, or its name when it gave none. */
    val device: String,
    val signedInAt: Instant,
    /** Whether an Organization admin other than the person can sign the device out. */
    val adminCanSignOut: Boolean
)
