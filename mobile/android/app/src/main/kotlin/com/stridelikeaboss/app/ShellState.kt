package com.stridelikeaboss.app

import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.feature.agents.GoalTitle
import com.stridelikeaboss.feature.boards.TaskTarget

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
    val person: String? = null,
    val fileName: String? = null,
    val goalTitle: GoalTitle? = null
) {
    /** The selected destination's back stack. */
    val stack: List<ShellRoute> get() = stacks.getValue(selected)

    /** Whether the selected destination shows its first screen. */
    val atRoot: Boolean get() = stack.size == 1

    /** Whether a review or one of its files is on top, whichever destination it was opened from. */
    val onReview: Boolean get() = stack.last().let { it is ShellRoute.Review || it is ShellRoute.ReviewFile }

    /** Whether a task is on top, whichever destination it was opened from. */
    val onTask: Boolean get() = stack.last() is ShellRoute.Task

    /** The top bar's title: the pushed screen's own (a task, goal, target, review or file), else the destination's. */
    val title: Int
        get() = when {
            onTask -> DesignR.string.task_title
            stack.last() is ShellRoute.Goal -> DesignR.string.goal_title
            onTarget -> DesignR.string.target_title
            onReview -> Destination.REVIEW.label
            else -> selected.label
        }

    /** The file's name, which titles the top bar in place of [title] while a review's file is on top and has one. */
    val fileTitle: String? get() = fileName?.takeIf { stack.last() is ShellRoute.ReviewFile }

    /** The goal's identifier, which titles the top bar in place of [title] while that goal is on top and shows. */
    val goalIdentifier: String? get() = goalTitle?.takeIf { stack.last() == ShellRoute.Goal(it.goalId) }?.identifier

    /** Whether a goal is on top, opened from its target. */
    private val onTargetsGoal: Boolean
        get() = stack.last() is ShellRoute.Goal && stack.getOrNull(stack.size - 2) is ShellRoute.Target

    /** The top bar's back arrow's name: the screen it goes back to where the design names one, else Back. */
    val backLabel: Int
        get() = when {
            onTargetsGoal -> DesignR.string.shell_back_to_target
            stack.last() is ShellRoute.ReviewFile -> DesignR.string.shell_back_to_review
            onTask && selected == Destination.BOARDS -> DesignR.string.shell_back_to_boards
            onTarget -> DesignR.string.shell_back_to_targets
            else -> DesignR.string.shell_back
        }

    /** Whether the navigation bar shows: not under a review, whose decision bar takes the bottom edge, nor a task. */
    val showsNavigationBar: Boolean get() = !onReview && !onTask

    /** Whether the top bar's avatar and the New task button show: on Now's first screen only. */
    val showsNowActions: Boolean get() = selected == Destination.NOW && atRoot

    /** Whether the top bar shows the Agents board's Live marker: on Agents' first screen only. */
    val showsAgentsActions: Boolean get() = selected == Destination.AGENTS && atRoot

    /** Whether a target is on top, whose top bar shows its Open on the web button. */
    val onTarget: Boolean get() = stack.last() is ShellRoute.Target

    /** Whether the screen draws its own title: beside the rail, Review's queue column and the status columns do. */
    fun titlesItself(besideRail: Boolean): Boolean =
        besideRail && ((selected == Destination.REVIEW && atRoot) || statusPanes != null)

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

    /** A task's review, opened from a Review card on Now or a goal's task in Review. */
    data class Review(val taskId: Int) : ShellRoute

    /** A changed file of a review, by its place in the review's stored diffs, which the file task draws. */
    data class ReviewFile(val taskId: Int, val index: Int) : ShellRoute

    /** A task's screen, by the ids and flags [target] carries, never the task itself. */
    data class Task(val target: TaskTarget) : ShellRoute

    /** A goal's screen, opened from the Agents board by the goal's id. */
    data class Goal(val goalId: Int) : ShellRoute

    /** A target's screen, opened from the Agents board's Targets side by the target's id. */
    data class Target(val targetId: Int) : ShellRoute
}

/** A sheet the shell holds over every destination. */
internal enum class ShellSheet {
    NEW_TASK
}
