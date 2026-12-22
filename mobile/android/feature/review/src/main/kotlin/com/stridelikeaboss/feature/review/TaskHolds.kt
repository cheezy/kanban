package com.stridelikeaboss.feature.review

/**
 * The screens each task's review shows on, counted, so a view model forgets a
 * review only when its last screen went. When a window's resize swaps the
 * phone's screen for the workspace, one of them holds the task throughout.
 */
internal class TaskHolds {
    private val counts = mutableMapOf<Int, Int>()

    fun enter(taskId: Int) {
        counts[taskId] = (counts[taskId] ?: 0) + 1
    }

    fun leave(taskId: Int) {
        val left = (counts[taskId] ?: return) - 1
        if (left > 0) counts[taskId] = left else counts -= taskId
    }

    operator fun contains(taskId: Int): Boolean = taskId in counts
}
