package com.stridelikeaboss.app

/**
 * What the shell shows: the selected destination, every destination's back
 * stack (each starts at its [ShellRoute.Home]), whether Settings is pushed
 * over them, the open sheet, and what the server said about the person.
 */
internal data class ShellState(
    val selected: Destination = Destination.NOW,
    val stacks: Map<Destination, List<ShellRoute>> = ROOTS,
    val settingsOpen: Boolean = false,
    val sheet: ShellSheet? = null,
    val waiting: Int = 0,
    val person: String? = null
) {
    /** The selected destination's back stack. */
    val stack: List<ShellRoute> get() = stacks.getValue(selected)

    /** Whether the selected destination shows its first screen. */
    val atRoot: Boolean get() = stack.size == 1

    /** Whether the top bar's avatar and the New task button show: on Now's first screen only. */
    val showsNowActions: Boolean get() = selected == Destination.NOW && atRoot

    /** Whether the screen beside the rail draws its own title, as Review's queue column does. */
    val titleInPane: Boolean get() = selected == Destination.REVIEW && atRoot

    /**
     * Whether back goes to Now: from another destination's first screen, with
     * Settings closed, as it does in Material's navigation bar apps.
     */
    val backGoesToNow: Boolean get() = !settingsOpen && atRoot && selected != Destination.NOW

    /** The count [destination]'s badge shows, or null when it shows none. Only Now has one. */
    fun badge(destination: Destination): Int? = waiting.takeIf { destination == Destination.NOW && it > 0 }

    companion object {
        val ROOTS: Map<Destination, List<ShellRoute>> =
            Destination.entries.associateWith { destination -> listOf(ShellRoute.Home(destination)) }
    }
}

/** A screen on a destination's back stack. */
internal sealed interface ShellRoute {
    /** A destination's first screen, at the bottom of its stack. */
    data class Home(val destination: Destination) : ShellRoute

    /** A task's review, opened from a Review card on Now. */
    data class Review(val taskId: Int) : ShellRoute

    /** A board, opened on [column]. */
    data class Board(val boardId: Long, val column: BoardColumn) : ShellRoute
}

/** A board's columns, as the server names them. */
internal enum class BoardColumn {
    BACKLOG,
    READY,
    DOING,
    REVIEW,
    DONE
}

/** A sheet the shell holds over every destination. */
internal enum class ShellSheet {
    NEW_TASK
}
