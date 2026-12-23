package com.stridelikeaboss.feature.review

import androidx.lifecycle.SavedStateHandle

/**
 * The file a person chose, kept through the app's process ending by its ids
 * alone: the review's [taskId], the file its screen [opened] on, or null in
 * the workspace, and the one [shown] since.
 */
internal data class KeptFile(val taskId: Int, val opened: Int?, val shown: Int) {
    /** Writes this to [saved] in place of the file kept before. */
    fun keep(saved: SavedStateHandle) {
        saved[TASK] = taskId
        saved[OPENED] = opened
        saved[SHOWN] = shown
    }

    companion object {
        private const val TASK = "diff_task"
        private const val OPENED = "diff_opened"
        private const val SHOWN = "diff_shown"

        /** The file [saved] keeps, or null when it keeps none. */
        fun read(saved: SavedStateHandle): KeptFile? {
            val taskId = saved.get<Int>(TASK) ?: return null
            val shown = saved.get<Int>(SHOWN) ?: return null
            return KeptFile(taskId, saved[OPENED], shown)
        }

        fun clear(saved: SavedStateHandle) {
            saved.remove<Int>(TASK)
            saved.remove<Int>(OPENED)
            saved.remove<Int>(SHOWN)
        }
    }
}
