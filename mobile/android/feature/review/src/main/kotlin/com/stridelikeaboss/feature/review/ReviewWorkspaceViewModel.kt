package com.stridelikeaboss.feature.review

import androidx.lifecycle.ViewModel
import dagger.hilt.android.lifecycle.HiltViewModel
import javax.inject.Inject
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.launch

/**
 * Puts the tablet's workspace together from the queue's, the review's and
 * the files' own view models, so a review reads and is decided there as on
 * the phone's screens. It loads nothing itself.
 */
@HiltViewModel
public class ReviewWorkspaceViewModel @Inject internal constructor() : ViewModel() {
    private val state = MutableStateFlow(ReviewWorkspaceUiState())
    internal val uiState: StateFlow<ReviewWorkspaceUiState> = state.asStateFlow()

    /** Shows [picked]'s review and files as they change; what another review left in either never shows. */
    internal suspend fun follow(
        queue: ReviewQueueViewModel,
        review: ReviewViewModel,
        diff: DiffViewModel,
        picked: Int?
    ): Unit = coroutineScope {
        launch {
            review.uiState.collect { shown -> if (picked != null && shown.taskId == picked) files(picked, shown, diff) }
        }
        combine(queue.uiState, review.uiState, diff.uiState) { waiting, shown, files ->
            ReviewWorkspaceUiState(
                picked = picked,
                review = shown.takeIf { picked != null && shown.taskId == picked } ?: ReviewUiState(),
                diff = files.takeIf { picked != null && files.taskId == picked } ?: DiffUiState(),
                placeholder = waiting.workspaceText
            )
        }.collect { next -> state.value = next }
    }

    /** Shows the file a row of the spec names, by its path: a 409 can leave the files a newer list than the spec's. */
    internal fun openFile(file: ReviewFile, review: ReviewViewModel, diff: DiffViewModel) {
        val shown = review.uiState.value
        if (shown.taskId != file.taskId) return
        val row = shown.review?.review?.files?.firstOrNull { listed -> listed.index == file.index }
        row?.let { listed -> diff.showFile(listed.path) }
    }

    /** The workspace went: it keeps nothing of the review unless a new configuration brings it back. */
    internal fun leave(changingConfigurations: Boolean) {
        if (!changingConfigurations) state.value = ReviewWorkspaceUiState()
    }

    private fun files(taskId: Int, shown: ReviewUiState, diff: DiffViewModel) {
        val review = shown.review?.review
        when {
            shown.over -> diff.settle(taskId)
            review != null -> diff.openBeside(taskId, review)
        }
    }
}
