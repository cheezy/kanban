package com.stridelikeaboss.app

/**
 * The Agents destination's one back stack, read as the columns beside the
 * rail: the [list], the picked target or goal with what was opened over it as
 * the [detail], and a [task] opened from it. Each is the state its own top bar
 * draws, so the phone's screens and the columns share one selection.
 */
internal data class StatusPanes(val list: ShellState, val detail: ShellState?, val task: ShellState?) {
    /** The detail column's own back stack, whose first screen is the picked target or goal. */
    val detailRoutes: List<ShellRoute> get() = detail?.stack?.drop(1).orEmpty()

    /** Whether the detail's top bar goes back: only over a screen the picked one opened. */
    val detailGoesBack: Boolean get() = detailRoutes.size > 1

    /** Whether system back takes a screen off rather than leaving the destination. */
    val goBack: Boolean get() = detail != null || task != null
}

/** The status columns, or null when the screen fills the window: another destination's, or a review with its files. */
internal val ShellState.statusPanes: StatusPanes?
    get() {
        if (selected != Destination.AGENTS || onReview) return null
        val behindTask = if (onTask) stack.dropLast(1) else stack
        return StatusPanes(
            list = withAgentsStack(stack.take(1)),
            detail = behindTask.takeIf { it.size > 1 }?.let(::withAgentsStack),
            task = takeIf { onTask }
        )
    }

private fun ShellState.withAgentsStack(routes: List<ShellRoute>): ShellState =
    copy(stacks = stacks + (Destination.AGENTS to routes))
