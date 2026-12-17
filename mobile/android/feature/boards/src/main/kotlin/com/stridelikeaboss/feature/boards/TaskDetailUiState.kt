package com.stridelikeaboss.feature.boards

import androidx.compose.runtime.Immutable
import java.time.Instant

/**
 * The task a screen opens, by id, with the board it is on when the caller
 * knows it. It opens scrolled to the comments when [opensAtComments], and says
 * its review was already decided when [reviewDecided] (a review push opened it).
 */
public data class TaskTarget(
    val taskId: Int,
    val boardId: Int? = null,
    val opensAtComments: Boolean = false,
    val reviewDecided: Boolean = false
)

/**
 * What the task screen shows of one task: the server's copy, else the one the
 * cache kept, marked offline, or that the task is gone. The web page opens
 * whenever the board is known, offline too, as the browser may reach it.
 */
@Immutable
internal data class TaskDetailUiState(
    val target: TaskTarget? = null,
    val task: TaskContent? = null,
    val fetchedAt: Instant? = null,
    val online: Boolean = true,
    val lastLoadFailed: Boolean = false,
    val gone: Boolean = false,
    /** The board of the last task shown, kept when the task goes so its page still opens. */
    val seenBoardId: Int? = null,
    /** The comments are still to be scrolled to, once the task shows. */
    val scrollToComments: Boolean = false
) {
    val isOffline: Boolean get() = !online || lastLoadFailed

    /** The fetch time the offline banner names, or null while the task shown is current. */
    val offlineSince: Instant? get() = fetchedAt.takeIf { isOffline && task != null }

    val content: TaskScreenContent
        get() = when {
            gone -> TaskScreenContent.GONE
            task != null -> TaskScreenContent.TASK
            isOffline -> TaskScreenContent.NOTHING_SAVED
            else -> TaskScreenContent.LOADING
        }

    /** The board the web page is on: the task's own, else the last one shown, else the one the caller named. */
    val webBoardId: Int? get() = task?.boardId ?: seenBoardId ?: target?.boardId

    val canOpenOnWeb: Boolean get() = webBoardId != null

    /** Whether the list still has to scroll to the comments. */
    val pendingScroll: Boolean get() = scrollToComments && content == TaskScreenContent.TASK

    /** Whether the Comments card is ringed, as on a task opened at its comments. */
    val ringsComments: Boolean get() = target?.opensAtComments == true && content == TaskScreenContent.TASK

    val showsDecided: Boolean get() = target?.reviewDecided == true && content == TaskScreenContent.TASK

    /** The list's items, top to bottom, in the board's order. */
    val items: List<TaskItem>
        get() = buildList {
            if (offlineSince != null) add(TaskItem.OFFLINE)
            when (content) {
                TaskScreenContent.LOADING -> add(TaskItem.LOADING)
                TaskScreenContent.NOTHING_SAVED -> add(TaskItem.NOTHING_SAVED)
                TaskScreenContent.GONE -> add(TaskItem.GONE)
                TaskScreenContent.TASK -> addAll(taskItems())
            }
        }

    /** Where the list scrolls to for the comments. */
    val commentsIndex: Int get() = items.indexOf(TaskItem.COMMENTS)

    private fun taskItems(): List<TaskItem> = buildList {
        add(TaskItem.HEADER)
        if (showsDecided) add(TaskItem.DECIDED)
        if (task?.archived == true) add(TaskItem.ARCHIVED)
        addAll(TaskItem.SECTIONS)
    }
}

/** One item of the task screen's list. */
internal enum class TaskItem {
    OFFLINE,
    LOADING,
    NOTHING_SAVED,
    GONE,
    HEADER,
    DECIDED,
    ARCHIVED,
    DESCRIPTION,
    CRITERIA,
    KEY_FILES,
    SECURITY,
    COMMENTS;

    companion object {
        /** The cards under the header and its notices. */
        val SECTIONS: List<TaskItem> = listOf(DESCRIPTION, CRITERIA, KEY_FILES, SECURITY, COMMENTS)
    }
}

/** What fills the screen under the top bar. */
internal enum class TaskScreenContent {
    LOADING,

    /** Offline, with no copy of this task on the device. */
    NOTHING_SAVED,

    /** A 404: the task is no longer on the person's boards. */
    GONE,
    TASK
}
