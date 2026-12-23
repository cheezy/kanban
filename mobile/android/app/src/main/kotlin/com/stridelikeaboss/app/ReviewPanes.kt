package com.stridelikeaboss.app

/**
 * Whether the Review destination shows its queue beside a review, as it does
 * beside the rail. The phone's screens and the workspace share one selection:
 * the review over the queue is the picked one, a file opened over it included.
 */
internal val ShellState.showsReviewWorkspace: Boolean
    get() = selected == Destination.REVIEW && (atRoot || stack[1] is ShellRoute.Review)

/** The task whose review is picked in the Review destination's queue, or null while none is. */
internal val ShellState.pickedReview: Int?
    get() = (stacks.getValue(Destination.REVIEW).getOrNull(1) as? ShellRoute.Review)?.taskId

/** Whether back closes the picked review rather than going to Now. */
internal val ShellState.backClosesReview: Boolean get() = showsReviewWorkspace && !atRoot

/** Whether the shell's own sheet or Settings is open over a review, whose keyboard shortcuts then wait. */
internal val ShellState.coversReview: Boolean get() = settingsOpen || sheet != null

/**
 * This state with the review of [taskId] over the queue in place of what was
 * there, with its file [file] over it when there is one, or the queue alone.
 */
internal fun ShellState.withPickedReview(taskId: Int?, file: Int? = null): ShellState {
    val queue = ShellState.ROOTS.getValue(Destination.REVIEW)
    val review = taskId?.let { id ->
        listOfNotNull(ShellRoute.Review(id), file?.let { index -> ShellRoute.ReviewFile(id, index) })
    }
    return copy(stacks = stacks + (Destination.REVIEW to queue + review.orEmpty()))
}
