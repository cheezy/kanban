package com.stridelikeaboss.feature.settings

import androidx.annotation.StringRes
import com.stridelikeaboss.core.data.PushSettings
import com.stridelikeaboss.core.data.SettingsAccount
import com.stridelikeaboss.core.data.SettingsChange
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.feature.settings.notify.NotifyOption
import com.stridelikeaboss.feature.settings.notify.QuietHours
import java.time.Instant

/** What Settings shows between the person and this device. */
internal enum class SettingsContent { LOADING, FAILED, NOTHING_SAVED, PLAN_REQUIRED, SETTINGS }

/** What shows over Settings: a time, the zone list, or the question before a sign-out. */
internal enum class SettingsDialog { STARTS, ENDS, ZONE, SIGN_OUT }

/** The part of Settings a change belongs to, under which its refusal shows. */
internal enum class SettingsField { MODES, DECISIONS, UPDATES, QUIET_HOURS, STARTS, ENDS, ZONE }

/** Why the last change was not saved, under the [field] it was made in. */
internal data class SettingsNotice(@StringRes val text: Int, val field: SettingsField)

/** The zones a search found; [query] is what they were searched by. */
internal data class ZoneResults(val query: String, val choices: List<ZoneChoice>)

/**
 * Settings as it shows: what the server last answered with the changes not
 * yet answered made on top, so a change shows at once and goes back by itself
 * when the server refuses it.
 */
internal data class SettingsUiState(
    val account: SettingsAccount? = null,
    val stored: PushSettings? = null,
    val fetchedAt: Instant? = null,
    /** The changes on their way, oldest first; the first is the one being saved. */
    val pending: List<SettingsChange> = emptyList(),
    /** The device's own zone, which shows until the server holds one. */
    val deviceZone: String = "",
    val online: Boolean = true,
    val lastLoadFailed: Boolean = false,
    // lesson-ok: it shows Loading, or a saved copy without Try again, and both have their screenshots
    val retrying: Boolean = false,
    val planRequired: Boolean = false,
    val notice: SettingsNotice? = null,
    val dialog: SettingsDialog? = null,
    val zones: ZoneResults? = null,
    val signingOut: Boolean = false
) {
    /** The settings that show, or null while there are none. */
    val settings: PushSettings? = stored?.let { held -> pending.fold(held) { shown, change -> shown.with(change) } }

    /** What shows may be out of date, and nothing can be changed. */
    private val offline: Boolean get() = !online || lastLoadFailed

    val content: SettingsContent
        get() = when {
            planRequired -> SettingsContent.PLAN_REQUIRED
            stored != null -> SettingsContent.SETTINGS
            !lastLoadFailed || retrying -> SettingsContent.LOADING
            online -> SettingsContent.FAILED
            else -> SettingsContent.NOTHING_SAVED
        }

    /** When what shows was fetched, while it may be out of date. */
    val offlineSince: Instant? get() = fetchedAt.takeIf { offline && content == SettingsContent.SETTINGS }

    /** Whether Try again helps: a device with no network asks by itself when it is back. */
    val canRetry: Boolean get() = online && lastLoadFailed && !retrying && !planRequired

    val canChange: Boolean get() = content == SettingsContent.SETTINGS && !offline && !signingOut

    /** Leaving while the device is being signed out would hide whether it was. */
    val canLeave: Boolean get() = !signingOut

    val canSignOut: Boolean get() = !signingOut

    val modes: List<NotifyOption> get() = NotifyOption.all(chosen = settings?.mode)

    /** The switches follow neither mode. */
    val showsCustom: Boolean get() = settings?.let { shown -> shown.mode == null } ?: false

    val decisions: List<SettingsEvent> get() = SettingsEvent.all(settings, decisions = true)

    val updates: List<SettingsEvent> get() = SettingsEvent.all(settings, decisions = false)

    val quietHoursOn: Boolean get() = settings?.quietHoursEnabled ?: false

    /** The quiet hours, in the server's zone wherever the phone is now. */
    val quietHours: QuietHours?
        get() = settings?.let { shown -> QuietHours(shown.quietStart, shown.quietEnd, shown.timeZone ?: deviceZone) }

    @get:StringRes
    val signedInText: Int
        get() = if (account?.adminCanSignOut == true) {
            DesignR.string.settings_signed_in_admin
        } else {
            DesignR.string.settings_signed_in
        }

    @get:StringRes
    val signOutLabel: Int
        get() = if (signingOut) DesignR.string.settings_signing_out else DesignR.string.settings_sign_out

    /** The zones to choose from; none until the first search answers. */
    val zoneChoices: List<ZoneChoice> get() = zones?.choices.orEmpty()

    /** What was searched for when no zone matches it. */
    val noZones: String? get() = zones?.takeIf { found -> found.choices.isEmpty() }?.query

    /** This state with no dialog open that changes a setting, for when none can be changed. */
    fun withoutChanging(): SettingsUiState =
        if (dialog == SettingsDialog.SIGN_OUT) this else copy(dialog = null, zones = null)

    fun isChosen(zone: ZoneChoice): Boolean = quietHours?.let { hours -> ZoneList.same(hours.zone, zone.id) } ?: false

    /** The notice under [field]; one for a row that quiet hours hide shows under their switch. */
    @StringRes
    fun noticeAt(field: SettingsField): Int? {
        val shown = notice ?: return null
        val hidden = !quietHoursOn && shown.field in QUIET_ROWS
        return shown.text.takeIf { field == if (hidden) SettingsField.QUIET_HOURS else shown.field }
    }

    private companion object {
        val QUIET_ROWS = setOf(SettingsField.STARTS, SettingsField.ENDS, SettingsField.ZONE)
    }
}

/** The part of Settings this change is made in. */
internal val SettingsChange.field: SettingsField
    get() = when (this) {
        is SettingsChange.Mode -> SettingsField.MODES
        is SettingsChange.Event -> if (event.isDecision) SettingsField.DECISIONS else SettingsField.UPDATES
        is SettingsChange.QuietHours -> SettingsField.QUIET_HOURS
        is SettingsChange.Start -> SettingsField.STARTS
        is SettingsChange.End -> SettingsField.ENDS
        is SettingsChange.Zone -> SettingsField.ZONE
    }
