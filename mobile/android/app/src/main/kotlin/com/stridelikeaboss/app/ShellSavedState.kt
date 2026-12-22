package com.stridelikeaboss.app

import android.os.Bundle
import androidx.lifecycle.SavedStateHandle
import com.stridelikeaboss.feature.boards.TaskTarget

/**
 * Keeps where the shell was in the activity's saved state, which outlives the
 * app's process. It holds ids and flags alone: a name, a count or a title is
 * asked for again.
 */
internal object ShellSavedState {
    /** The state [handle] kept, or null when it kept none. */
    fun read(handle: SavedStateHandle): ShellState? = handle.get<Bundle>(KEY)?.let(::stateOf)

    /** Asks [state] for what to keep each time Android saves the activity. */
    fun keep(handle: SavedStateHandle, state: () -> ShellState) {
        handle.setSavedStateProvider(KEY) { bundleOf(state()) }
    }

    private fun bundleOf(state: ShellState): Bundle = Bundle().apply {
        putString(SELECTED, state.selected.name)
        putBoolean(SETTINGS, state.settingsOpen)
        putString(SHEET, state.sheet?.name)
        for ((destination, stack) in state.stacks) {
            putStringArrayList(destination.name, ArrayList(stack.drop(1).mapNotNull(::codeOf)))
        }
    }

    private fun stateOf(bundle: Bundle): ShellState = ShellState(
        selected = Destination.entries.find { it.name == bundle.getString(SELECTED) } ?: Destination.NOW,
        stacks = ShellState.ROOTS.mapValues { (destination, root) ->
            root + routesOf(bundle.getStringArrayList(destination.name).orEmpty())
        },
        settingsOpen = bundle.getBoolean(SETTINGS),
        sheet = ShellSheet.entries.find { it.name == bundle.getString(SHEET) }
    )

    private fun codeOf(route: ShellRoute): String? = when (route) {
        is ShellRoute.Home -> null
        is ShellRoute.Review -> "$REVIEW:${route.taskId}"
        is ShellRoute.ReviewFile -> "$FILE:${route.taskId}:${route.index}"
        is ShellRoute.Task -> with(route.target) { "$TASK:$taskId:${boardId ?: ""}:$opensAtComments:$reviewDecided" }
        is ShellRoute.Goal -> "$GOAL:${route.goalId}"
        is ShellRoute.Target -> "$TARGET:${route.targetId}"
    }

    /** The screens [codes] name, up to the first one that names none, since a screen shows over the one before it. */
    private fun routesOf(codes: List<String>): List<ShellRoute> =
        codes.asSequence().map(::routeOf).takeWhile { it != null }.filterNotNull().toList()

    private fun routeOf(code: String): ShellRoute? {
        val parts = code.split(':')
        val id = parts.getOrNull(1)?.toIntOrNull() ?: return null
        return when (parts.first()) {
            REVIEW -> ShellRoute.Review(id)
            FILE -> parts.getOrNull(2)?.toIntOrNull()?.let { ShellRoute.ReviewFile(id, it) }
            TASK -> taskOf(id, parts.drop(2))
            GOAL -> ShellRoute.Goal(id)
            TARGET -> ShellRoute.Target(id)
            else -> null
        }
    }

    private fun taskOf(id: Int, facts: List<String>): ShellRoute? {
        if (facts.size != TASK_FACTS) return null
        val (board, comments, decided) = facts
        return ShellRoute.Task(
            TaskTarget(
                taskId = id,
                boardId = board.toIntOrNull(),
                opensAtComments = comments.toBoolean(),
                reviewDecided = decided.toBoolean()
            )
        )
    }

    const val KEY = "stride.shell"
    private const val SELECTED = "selected"
    private const val SETTINGS = "settings"
    private const val SHEET = "sheet"
    private const val REVIEW = "review"
    private const val FILE = "file"
    private const val TASK = "task"
    private const val GOAL = "goal"
    private const val TARGET = "target"
    private const val TASK_FACTS = 3
}
