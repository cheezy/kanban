package com.stridelikeaboss.feature.boards

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.stridelikeaboss.core.data.TaskDetail
import com.stridelikeaboss.core.data.TaskLoad
import com.stridelikeaboss.core.data.TaskSource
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
 * Holds the task the task screen shows, from the server, else the copy the
 * cache kept, fetched again when the network comes back. Only the latest
 * request's answer shows, and none from before the screen last closed.
 */
@HiltViewModel
public class TaskDetailViewModel @Inject internal constructor(private val source: Lazy<TaskSource>) : ViewModel() {
    private val state = MutableStateFlow(TaskDetailUiState())
    internal val uiState: StateFlow<TaskDetailUiState> = state.asStateFlow()

    private val effects = Channel<TaskEffect>(Channel.BUFFERED)

    /** The web pages to open, once each. */
    internal val requests: Flow<TaskEffect> = effects.receiveAsFlow()

    /** Bumped by each request, so only the latest one's answer shows. */
    private var request = 0

    /** Bumped by [leave], so an answer that set out for a closed screen is dropped. */
    private var session = 0
    private var following: Job? = null

    /** Shows [target]; the task already open keeps what it shows. */
    internal fun open(target: TaskTarget) {
        if (following != null && state.value.target == target) return
        forget()
        state.value = TaskDetailUiState(target = target, scrollToComments = target.opensAtComments)
        val asked = session
        following = viewModelScope.launch { follow(asked, target.taskId) }
        viewModelScope.launch { load(asked, target.taskId) }
    }

    /**
     * The screen of [target] went: it forgets the task unless a new
     * configuration brings the screen straight back, or a task opened in its
     * place shows already, since the old screen goes after the new one came.
     */
    internal fun leave(target: TaskTarget, changingConfigurations: Boolean) {
        if (!changingConfigurations && state.value.target == target) forget()
    }

    /** The list scrolled to the comments; it does so once. */
    internal fun didScroll() {
        state.update { shown -> shown.copy(scrollToComments = false) }
    }

    /** Open on the web, and Older comments are on the web: the host opens the task's page while the board is known. */
    internal fun openOnWeb() {
        val shown = state.value
        val taskId = shown.target?.taskId ?: return
        val boardId = shown.webBoardId ?: return
        effects.trySend(TaskEffect.OpenOnWeb(boardId, taskId))
    }

    private fun forget() {
        session += 1
        request += 1
        following?.cancel()
        following = null
        state.value = TaskDetailUiState()
    }

    private suspend fun load(asked: Int, taskId: Int) {
        request += 1
        val started = request
        val result = source.get().load(taskId) { task, fetchedAt ->
            val current = asked == session && started == request
            if (current) show(task, fetchedAt)
            current
        }
        if (asked != session || started != request) return
        when (result) {
            TaskLoad.Loaded -> Unit

            TaskLoad.Gone -> state.update { shown ->
                shown.copy(task = null, fetchedAt = null, lastLoadFailed = false, gone = true, scrollToComments = false)
            }

            TaskLoad.Failed -> fail(asked, started, taskId)
        }
    }

    /** A failure keeps what shows; with nothing shown, and the task not gone, the cache's copy shows, marked offline. */
    private suspend fun fail(asked: Int, started: Int, taskId: Int) {
        state.update { shown -> shown.copy(lastLoadFailed = true) }
        if (state.value.task != null || state.value.gone) return
        val saved = source.get().cached(taskId) ?: return
        if (asked != session || started != request) return
        show(saved.task, saved.fetchedAt)
        state.update { shown -> shown.copy(lastLoadFailed = true) }
    }

    private suspend fun follow(asked: Int, taskId: Int) {
        source.get().online().collect { online ->
            if (asked != session) return@collect
            val cameBack = online && !state.value.online
            state.update { shown -> shown.copy(online = online) }
            if (cameBack) viewModelScope.launch { load(asked, taskId) }
        }
    }

    private fun show(task: TaskDetail, fetchedAt: Instant) {
        val content = TaskContent(task)
        state.update { shown ->
            shown.copy(
                task = content,
                fetchedAt = fetchedAt,
                lastLoadFailed = false,
                gone = false,
                seenBoardId = content.boardId
            )
        }
    }
}

/** What the task screen asks of its host, once each. */
internal sealed interface TaskEffect {
    /** The host opens the task [taskId] of the board [boardId] on the web. */
    data class OpenOnWeb(val boardId: Int, val taskId: Int) : TaskEffect
}
