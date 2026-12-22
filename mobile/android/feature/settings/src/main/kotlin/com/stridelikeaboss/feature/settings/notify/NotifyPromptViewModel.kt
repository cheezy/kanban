package com.stridelikeaboss.feature.settings.notify

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.stridelikeaboss.core.data.NotificationChoice
import com.stridelikeaboss.core.data.NotifyMode
import com.stridelikeaboss.core.push.NotifyAnswer
import com.stridelikeaboss.core.push.PushStoreException
import dagger.Lazy
import dagger.hilt.android.lifecycle.HiltViewModel
import javax.inject.Inject
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.flow.updateAndGet
import kotlinx.coroutines.launch

/** What the prompt asks the screen to do once. */
internal enum class NotifyEffect { ASK_PERMISSION }

/**
 * Holds Turn on notifications: its choices, and the one answer that ends it on
 * this device. A session counter drops whatever set out before a sign-out.
 */
@HiltViewModel
public class NotifyPromptViewModel @Inject internal constructor(private val services: Lazy<NotifyServices>) :
    ViewModel(),
    NotifySession {
    private val state = MutableStateFlow(NotifyPromptUiState())
    internal val uiState: StateFlow<NotifyPromptUiState> = state.asStateFlow()

    private val shown = MutableStateFlow(NotifyGate.READING)
    override val gate: StateFlow<NotifyGate> = shown.asStateFlow()

    private val requests = Channel<NotifyEffect>(Channel.BUFFERED)
    internal val effects: Flow<NotifyEffect> = requests.receiveAsFlow()

    private var session = 0
    private var opened = false

    init {
        viewModelScope.launch {
            val read = readGate()
            state.update { it.copy(deviceZone = services.get().deviceZone()) }
            shown.value = read
        }
    }

    /** Reads the settings the server holds, once for each session: a rotation reads nothing again. */
    internal fun open() {
        if (opened) return
        opened = true
        val asked = session
        viewModelScope.launch {
            val held = services.get().settings.load()
            if (asked == session && state.value.canAnswer) state.update { it.copy(held = held) }
        }
    }

    internal fun choose(mode: NotifyMode) {
        if (state.value.canAnswer) state.update { it.copy(pickedMode = mode) }
    }

    internal fun setQuietHours(on: Boolean) {
        if (state.value.canAnswer) state.update { it.copy(pickedQuietHours = on) }
    }

    internal fun dismissNotice() {
        state.update { it.copy(saveFailed = false) }
    }

    /** Asks Android 13 and later for the permission first; an earlier Android has none to ask for. */
    internal fun turnOn() {
        if (!state.value.canAnswer) return
        val access = services.get().access
        if (access.asksPermission) {
            state.update { it.copy(step = NotifyStep.ASKING, saveFailed = false) }
            requests.trySend(NotifyEffect.ASK_PERMISSION)
        } else {
            save(granted = access.enabled())
        }
    }

    /** The person's answer to Android; one that nobody here waits for changes nothing. */
    internal fun onPermission(granted: Boolean) {
        if (state.value.step == NotifyStep.ASKING) save(granted)
    }

    /** Leaves everything as it is, for good on this device. */
    internal fun notNow() {
        if (!state.value.canAnswer) return
        state.update { it.copy(step = NotifyStep.SAVING) }
        viewModelScope.launch { answer(NotifyAnswer.NOT_NOW) }
    }

    override fun start() {
        services.get().push.registerInBackground()
    }

    /** Not while an answer is on its way, which ends the prompt itself. */
    override fun putAside() {
        if (shown.value == NotifyGate.ASK && state.value.canAnswer) shown.value = NotifyGate.ANSWERED
    }

    override fun forget() {
        session += 1
        opened = false
        state.update { NotifyPromptUiState(deviceZone = it.deviceZone) }
    }

    /**
     * Saves what shows, now the person's own choices, then sends the token if it
     * was [granted]; a denial keeps the choices all the same.
     */
    private fun save(granted: Boolean) {
        state.update {
            it.copy(
                pickedMode = it.mode,
                pickedQuietHours = it.quietHoursOn,
                step = NotifyStep.SAVING,
                saveFailed = false
            )
        }
        val asked = session
        viewModelScope.launch {
            val saved = store(asked)
            if (asked != session) return@launch
            if (saved) {
                answer(NotifyAnswer.TURNED_ON)
                if (granted) services.get().push.registerInBackground()
            } else {
                state.update { it.copy(step = NotifyStep.CHOOSING, saveFailed = true) }
            }
        }
    }

    /**
     * Reads the settings again just before the save, since only the server knows
     * whether it holds a zone: the device's is sent when it holds none.
     */
    private suspend fun store(asked: Int): Boolean {
        val held = services.get().settings.load() ?: return false
        if (asked != session) return false
        val chosen = state.updateAndGet { it.copy(held = held) }
        return services.get().settings.save(
            NotificationChoice(
                mode = chosen.mode,
                quietHoursEnabled = chosen.quietHoursOn,
                timeZone = if (held.timeZone == null) services.get().deviceZone() else null
            )
        )
    }

    /** Ends the prompt; an answer the device cannot keep ends it until the next launch. */
    private suspend fun answer(answer: NotifyAnswer) {
        try {
            services.get().answers.record(answer)
        } catch (_: PushStoreException) {
            // The next launch asks again.
        }
        shown.value = NotifyGate.ANSWERED
    }

    private suspend fun readGate(): NotifyGate = try {
        if (services.get().answers.answer() == null) NotifyGate.ASK else NotifyGate.ANSWERED
    } catch (_: PushStoreException) {
        NotifyGate.ANSWERED
    }
}
