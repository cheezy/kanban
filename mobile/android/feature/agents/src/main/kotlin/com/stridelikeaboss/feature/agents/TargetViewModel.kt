package com.stridelikeaboss.feature.agents

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.stridelikeaboss.core.data.TargetDetail
import com.stridelikeaboss.core.data.TargetDetailSource
import com.stridelikeaboss.core.data.TargetLoad
import dagger.Lazy
import dagger.hilt.android.lifecycle.HiltViewModel
import java.time.Instant
import javax.inject.Inject
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/**
 * Holds the target the Target screen shows, from the server, else the copy
 * the cache kept. An answer that set out before a newer one showed, or for
 * another target or person, is dropped. After a 404 no copy shows, saved or
 * not, until the server answers with the target again.
 */
@HiltViewModel
public class TargetViewModel @Inject internal constructor(private val source: Lazy<TargetDetailSource>) :
    ViewModel(),
    AgentsSession {
    private val state = MutableStateFlow(TargetUiState())
    internal val uiState: StateFlow<TargetUiState> = state.asStateFlow()

    private val effectChannel = Channel<TargetEffect>(Channel.BUFFERED)

    /** What the screen does once, such as opening a goal; held while the screen is away, so none is lost. */
    internal val effects: Flow<TargetEffect> = effectChannel.receiveAsFlow()

    /** Bumped by each request, so an older answer that lands after a newer one never replaces it. */
    private var requests = 0

    /** The request whose answer, the target or a 404, shows; a saved copy is no answer. */
    private var shownRequest = 0

    /** Bumped when another target opens and by [forget], so an answer that set out before is dropped. */
    private var session = 0

    /** Follows the connection while the screen shows. */
    private var following: Job? = null

    /** The shell came back to the front: the target on screen loads again. */
    override fun start() {
        val targetId = state.value.targetId ?: return
        if (following != null) reload(targetId)
    }

    override fun forget() {
        stopFollowing()
        session += 1
        state.value = TargetUiState()
    }

    /** The screen of [targetId] shows. A target it showed before, as behind a goal, stays while it loads again. */
    internal fun open(targetId: Int) {
        val same = state.value.targetId == targetId
        if (same && following != null) return
        if (!same) {
            forget()
            state.value = TargetUiState(targetId = targetId)
        }
        val asked = session
        following = viewModelScope.launch { follow(asked, targetId) }
        reload(targetId)
    }

    /**
     * The screen of [targetId] went, unless a new configuration brings it
     * straight back. A target picked beside the list opens before the one it
     * replaces goes, so the older screen leaves the newer target followed.
     */
    internal fun leave(targetId: Int, changingConfigurations: Boolean) {
        if (changingConfigurations || state.value.targetId != targetId) return
        stopFollowing()
    }

    private fun stopFollowing() {
        following?.cancel()
        following = null
    }

    /** A pull to refresh: asks again and replaces what shows, the saved copy too. */
    internal fun refresh() {
        val targetId = state.value.targetId ?: return
        if (state.value.refreshing) return
        val asked = session
        state.update { now -> now.copy(refreshing = true) }
        viewModelScope.launch {
            load(asked, targetId)
            if (asked == session) state.update { now -> now.copy(refreshing = false) }
        }
    }

    internal fun openGoal(goal: TargetGoalContent): Unit = ask(TargetEffect.OpenGoal(goal.id))

    internal fun showGoals(): Unit = ask(TargetEffect.ShowGoals)

    /** Opens the web page of the target shown, for a viewer as for its owner. */
    internal fun openOnWeb() {
        val shown = state.value
        val targetId = shown.targetId ?: return
        if (shown.canOpenOnWeb) ask(TargetEffect.OpenOnWeb(targetId))
    }

    private fun ask(effect: TargetEffect) {
        viewModelScope.launch { effectChannel.send(effect) }
    }

    private fun reload(targetId: Int) {
        val asked = session
        viewModelScope.launch { load(asked, targetId) }
    }

    /** Shows the server's target, or the not-found screen, or keeps what shows when neither came. */
    private suspend fun load(asked: Int, targetId: Int) {
        requests += 1
        val request = requests
        val result = source.get().load(targetId) { detail, fetchedAt ->
            val current = isNewest(asked, request)
            if (current) {
                shownRequest = request
                show(detail, fetchedAt)
            }
            current
        }
        if (!isNewest(asked, request)) return
        when (result) {
            TargetLoad.LOADED -> Unit
            TargetLoad.GONE -> showNotFound(request)
            TargetLoad.FAILED -> fail(asked, request, targetId)
        }
    }

    private fun isNewest(asked: Int, request: Int): Boolean = asked == session && request > shownRequest

    /** What shows stays; with nothing shown the saved copy does, unless an answer landed while the cache was read. */
    private suspend fun fail(asked: Int, request: Int, targetId: Int) {
        if (state.value.awaitsAnswer) {
            val kept = source.get().cached(targetId)
            if (!isNewest(asked, request)) return
            if (kept != null && state.value.awaitsAnswer) show(kept.detail, kept.fetchedAt)
        }
        state.update { now -> now.copy(lastLoadFailed = true) }
    }

    /** Follows the connection, asking again when it comes back, until [leave] ends it. */
    private suspend fun follow(asked: Int, targetId: Int) {
        source.get().online().collect { online ->
            val cameBack = online && !state.value.online
            state.update { now -> now.copy(online = online) }
            if (cameBack) load(asked, targetId)
        }
    }

    private fun show(detail: TargetDetail, fetchedAt: Instant) {
        val content = TargetDetailContent.of(detail)
        state.update { now ->
            now.copy(target = content, fetchedAt = fetchedAt, lastLoadFailed = false, gone = false)
        }
    }

    /** The source forgot the saved copy before it said the target is gone. */
    private fun showNotFound(request: Int) {
        shownRequest = request
        state.update { now -> now.copy(target = null, fetchedAt = null, lastLoadFailed = false, gone = true) }
    }
}
