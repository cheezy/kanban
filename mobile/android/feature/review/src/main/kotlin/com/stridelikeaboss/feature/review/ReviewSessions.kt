package com.stridelikeaboss.feature.review

/**
 * The Review queue's session with what a review kept through the app's process
 * ending: at Sign in the notes and the picked file go with the person who left,
 * though no review has shown since.
 */
public class ReviewSessions(
    private val queue: ReviewSession,
    private val changes: RequestChangesViewModel,
    private val diff: DiffViewModel
) : ReviewSession by queue {
    override fun forget() {
        queue.forget()
        changes.close()
        diff.forget()
    }
}
