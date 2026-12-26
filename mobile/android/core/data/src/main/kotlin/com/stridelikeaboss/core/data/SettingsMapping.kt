package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.ApiRefusal
import com.stridelikeaboss.core.network.generated.models.Me
import com.stridelikeaboss.core.network.generated.models.MeOrganization
import com.stridelikeaboss.core.network.generated.models.NotificationSettings
import com.stridelikeaboss.core.network.generated.models.NotificationSettingsUpdate
import com.stridelikeaboss.core.network.generated.models.PushSwitches
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import java.util.Locale

/** Fails with a `DateTimeParseException` on a time the app cannot read, which counts as no answer. */
public fun NotificationSettings.toPushSettings(): PushSettings = PushSettings(
    on = PushEvent.entries.filter { event -> switches.isOn(event) }.toSet(),
    quietHoursEnabled = quietHoursEnabled,
    quietStart = LocalTime.parse(quietStart),
    quietEnd = LocalTime.parse(quietEnd),
    timeZone = timeZone
)

private fun PushSwitches.isOn(event: PushEvent): Boolean = when (event) {
    PushEvent.REVIEW_REQUESTED -> reviewRequested
    PushEvent.TASK_RELEASED -> taskUnclaimed
    PushEvent.CLAIM_EXPIRED -> claimExpired
    PushEvent.GOAL_HOOK_FAILED -> afterGoalFailed
    PushEvent.REVIEW_RECORDED -> taskReviewed
    PushEvent.GOAL_COMPLETED -> goalCompleted
    PushEvent.TARGET_STATUS_CHANGED -> targetStatusChanged
    PushEvent.MENTIONED -> mentioned
    PushEvent.AGENT_WAITING -> agentWaiting
}

/** A mode goes with its switches: the server keeps the switches of a mode it already holds. */
internal fun SettingsChange.toUpdate(): NotificationSettingsUpdate = when (this) {
    is SettingsChange.Mode -> NotificationSettingsUpdate(
        mode = mode.wire(),
        switches = PushEvent.entries.associate { event -> event.wire to (event in mode.events) }
    )

    is SettingsChange.Event -> NotificationSettingsUpdate(switches = mapOf(event.wire to on))

    is SettingsChange.QuietHours -> NotificationSettingsUpdate(quietHoursEnabled = on, timeZone = zone)

    is SettingsChange.Start -> NotificationSettingsUpdate(quietStart = WIRE_TIME.format(time))

    is SettingsChange.End -> NotificationSettingsUpdate(quietEnd = WIRE_TIME.format(time))

    is SettingsChange.Zone -> NotificationSettingsUpdate(timeZone = id)
}

private fun NotifyMode.wire(): NotificationSettingsUpdate.Mode = when (this) {
    NotifyMode.DECISIONS -> NotificationSettingsUpdate.Mode.decisions
    NotifyMode.EVERY -> NotificationSettingsUpdate.Mode.every
}

/** What the server's 4xx answer means for the change that was being saved. */
internal fun ApiRefusal.toSave(): SettingsSave = when {
    planRequired() -> SettingsSave.PlanRequired
    status != UNPROCESSABLE -> SettingsSave.Refused(SaveRefusal.NOT_SAVED)
    refusalFieldError(body, "time_zone") != null -> SettingsSave.Refused(SaveRefusal.ZONE_UNKNOWN)
    refusalFieldError(body, "quiet_start") != null -> SettingsSave.Refused(SaveRefusal.SAME_TIME)
    refusalFieldError(body, "quiet_end") != null -> SettingsSave.Refused(SaveRefusal.SAME_TIME)
    else -> SettingsSave.Refused(SaveRefusal.NOT_SAVED)
}

internal fun ApiRefusal.toLoad(): SettingsLoad = if (planRequired()) SettingsLoad.PlanRequired else SettingsLoad.Failed

private fun ApiRefusal.planRequired(): Boolean = status == FORBIDDEN && refusalField(body, "error") == PLAN_REQUIRED

/** The person and this device; an admin is not told that an admin can sign the device out. */
public fun Me.toAccount(): SettingsAccount = SettingsAccount(
    name = user.displayName,
    organization = organization?.name,
    device = device.model ?: device.name,
    signedInAt = device.signedInAt.toInstant(),
    adminCanSignOut = organization?.let { it.role != MeOrganization.Role.org_admin } ?: false
)

private val WIRE_TIME: DateTimeFormatter = DateTimeFormatter.ofPattern("HH:mm", Locale.ROOT)
private const val FORBIDDEN = 403
private const val UNPROCESSABLE = 422
private const val PLAN_REQUIRED = "plan_required"
