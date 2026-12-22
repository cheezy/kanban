package com.stridelikeaboss.feature.settings

import androidx.annotation.StringRes
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.stridelikeaboss.core.data.PushSettings
import com.stridelikeaboss.core.data.SaveRefusal
import com.stridelikeaboss.core.data.SettingsChange
import com.stridelikeaboss.core.data.SettingsLoad
import com.stridelikeaboss.core.data.SettingsSave
import com.stridelikeaboss.core.designsystem.R as DesignR
import dagger.Lazy
import dagger.hilt.android.lifecycle.HiltViewModel
import java.time.Instant
import java.util.Locale
import javax.inject.Inject
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Holds Settings, over `GET` and `PUT /api/me/notification_settings`. A change
 * shows at once and is saved in its turn, one request at a time; one the
 * server refuses goes back, with the reason under it.
 */
@HiltViewModel
public class SettingsViewModel @Inject internal constructor(private val services: Lazy<SettingsServices>) :
    ViewModel(),
    SettingsSession {
    private val state = MutableStateFlow(SettingsUiState())
    internal val uiState: StateFlow<SettingsUiState> = state.asStateFlow()

    /** Numbers the reads, so an older answer never replaces a newer one. */
    private var reads = 0
    private var shownRead = 0

    /** Counts the saved changes, so a read that set out before one never puts the older settings back. */
    private var saves = 0

    /** Bumped by [forget], so an answer that set out before a sign-out is dropped. */
    private var session = 0
    private var following: Job? = null
    private var sending: Job? = null
    private var searching: Job? = null

    override fun start() {
        if (state.value.signingOut) return
        state.update { now -> now.copy(deviceZone = services.get().deviceZone()) }
        if (following == null) following = viewModelScope.launch { follow() }
        viewModelScope.launch { load() }
    }

    override fun close() {
        following?.cancel()
        following = null
        closeDialog()
        dismissNotice()
    }

    /** Leaves a sign-out on its way running: nothing of the person may stay behind. */
    override fun forget() {
        session += 1
        following?.cancel()
        following = null
        searching?.cancel()
        dropPending()
        state.value = SettingsUiState()
    }

    /** Try again: asks for the settings the last read did not get. */
    internal fun retry() {
        if (!state.value.canRetry) return
        val asked = session
        state.update { now -> now.copy(retrying = true) }
        viewModelScope.launch {
            load()
            if (asked == session) state.update { now -> now.copy(retrying = false) }
        }
    }

    /** Shows [change] and saves it after those on their way; the server would refuse quiet hours that end as they start. */
    internal fun change(change: SettingsChange) {
        val shown = state.value.settings ?: return
        if (!state.value.canChange) return
        val changed = shown.with(change)
        if (changed == shown) return
        if (changed.quietStart == changed.quietEnd) {
            state.update { now -> now.copy(notice = SaveRefusal.SAME_TIME.under(change)) }
            return
        }
        state.update { now -> now.copy(pending = now.pending + change, notice = null) }
        if (sending == null) sending = viewModelScope.launch { send() }
    }

    internal fun dismissNotice() {
        state.update { now -> now.copy(notice = null) }
    }

    /** Opens [dialog]; one that changes a setting opens only while settings can change. */
    internal fun open(dialog: SettingsDialog) {
        val now = state.value
        val answers = if (dialog == SettingsDialog.SIGN_OUT) now.canSignOut else now.canChange
        if (answers) state.update { it.copy(dialog = dialog, zones = null) }
    }

    internal fun closeDialog() {
        searching?.cancel()
        state.update { now -> now.copy(dialog = null, zones = null) }
    }

    /** Searches the zones by [query]; a newer search takes the place of one still on its way. */
    internal fun searchZones(query: String, locale: Locale) {
        searching?.cancel()
        searching = viewModelScope.launch {
            val found = services.get().zones.matching(query, locale)
            state.update { now -> now.copy(zones = ZoneResults(query.trim(), found)) }
        }
    }

    /**
     * Signs the device out, dropping the changes on their way. It finishes even
     * if Settings goes meanwhile; tokens that would not go leave Settings open.
     */
    internal fun signOut() {
        if (!state.value.canSignOut) return
        dropPending()
        val asked = session
        state.update { now -> now.copy(signingOut = true, dialog = null, notice = null) }
        viewModelScope.launch {
            val cleared = withContext(NonCancellable) {
                services.get().signOut.run(online = services.get().source.online().first())
            }
            if (cleared || asked != session) return@launch
            state.update { now -> now.copy(signingOut = false) }
            // A read that answered during the sign-out was dropped, so ask again when nothing shows.
            if (state.value.stored == null) load()
        }
    }

    /** Follows the connection until [close] stops it, reading again when it comes back. */
    private suspend fun follow() {
        services.get().source.online().collect { online ->
            val cameBack = online && !state.value.online
            state.update { now -> now.copy(online = online).let { if (online) it else it.withoutChanging() } }
            if (cameBack) viewModelScope.launch { load() }
        }
    }

    /** Reads the settings and the person; a failure keeps what shows, or shows the saved copies when nothing does. */
    private suspend fun load() {
        val asked = session
        reads += 1
        val read = reads
        viewModelScope.launch { loadAccount(asked) }
        val savesThen = saves
        val result = services.get().source.load { settings, fetchedAt ->
            // A read that set out before a save landed may hold the settings as they were.
            val current = takes(asked, read) && savesThen == saves
            if (current) {
                shownRead = read
                show(settings, fetchedAt)
            }
            current
        }
        if (!takes(asked, read)) return
        when (result) {
            SettingsLoad.Loaded -> {
                shownRead = read
                state.update { now -> now.copy(lastLoadFailed = false, planRequired = false) }
            }

            SettingsLoad.PlanRequired -> {
                shownRead = read
                lock()
            }

            SettingsLoad.Failed -> fail(asked, read)
        }
    }

    /** Whether read number [read] still counts: nothing newer has answered, and nobody is signing out. */
    private fun takes(asked: Int, read: Int): Boolean = asked == session && read >= shownRead && !state.value.signingOut

    private suspend fun fail(asked: Int, read: Int) {
        val kept = if (state.value.stored == null) services.get().source.cached() else null
        if (!takes(asked, read)) return
        if (kept != null && state.value.stored == null) show(kept.settings, kept.fetchedAt)
        state.update { now -> now.copy(lastLoadFailed = true).withoutChanging() }
    }

    private suspend fun loadAccount(asked: Int) {
        val source = services.get().source
        val account = source.account() ?: if (state.value.account == null) source.cachedAccount() else null
        if (account != null && asked == session) state.update { now -> now.copy(account = account) }
    }

    private fun show(settings: PushSettings, fetchedAt: Instant) =
        state.update { now -> now.copy(stored = settings, fetchedAt = fetchedAt) }

    /** Saves the changes on their way, oldest first, until none is left. */
    private suspend fun send() {
        while (true) {
            val now = state.value
            val change = now.pending.firstOrNull() ?: break
            settle(change, services.get().source.save(change.sentOver(now.stored)))
        }
        sending = null
    }

    /** Quiet hours need a zone, so the first time they go on while the server holds none they take the device's. */
    private fun SettingsChange.sentOver(stored: PushSettings?): SettingsChange =
        if (this is SettingsChange.QuietHours && on && stored?.timeZone == null) {
            copy(zone = services.get().deviceZone())
        } else {
            this
        }

    private fun settle(change: SettingsChange, answer: SettingsSave) = when (answer) {
        is SettingsSave.Saved -> {
            saves += 1
            state.update { now ->
                now.copy(stored = answer.settings, fetchedAt = answer.savedAt, pending = now.pending.drop(1))
            }
        }

        is SettingsSave.Refused -> state.update { now ->
            now.copy(pending = now.pending.drop(1), notice = answer.reason.under(change))
        }

        SettingsSave.PlanRequired -> {
            // A read that set out before this answer must not unlock Settings.
            shownRead = reads + 1
            lock()
        }
    }

    /** The plan no longer includes the app: nothing here can change, though the device can still sign out. */
    private fun lock() {
        dropPending()
        state.update { now ->
            now.copy(planRequired = true, lastLoadFailed = false, notice = null).withoutChanging()
        }
    }

    private fun dropPending() {
        sending?.cancel()
        sending = null
        state.update { now -> now.copy(pending = emptyList()) }
    }
}

private fun SaveRefusal.under(change: SettingsChange): SettingsNotice = SettingsNotice(text, change.field)

@get:StringRes
private val SaveRefusal.text: Int
    get() = when (this) {
        SaveRefusal.SAME_TIME -> DesignR.string.settings_quiet_same_time
        SaveRefusal.ZONE_UNKNOWN -> DesignR.string.settings_zone_unknown
        SaveRefusal.NOT_SAVED -> DesignR.string.settings_not_saved
    }
