package com.stridelikeaboss.feature.review

import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.data.Decision
import com.stridelikeaboss.core.data.DecisionAction
import com.stridelikeaboss.core.data.DecisionDetail
import com.stridelikeaboss.core.data.DecisionSection
import com.stridelikeaboss.core.data.DecisionVerdict
import com.stridelikeaboss.core.data.QueuedReview
import com.stridelikeaboss.core.data.ReviewChangeSize
import com.stridelikeaboss.core.designsystem.component.AgentAvatarContent
import com.stridelikeaboss.core.designsystem.component.Priority
import com.stridelikeaboss.core.designsystem.component.ReviewQueueCardContent
import com.stridelikeaboss.core.designsystem.component.ReviewSizeLabel
import com.stridelikeaboss.core.designsystem.component.Verdict
import com.stridelikeaboss.core.designsystem.component.VerdictSection
import com.stridelikeaboss.core.designsystem.component.VerdictState
import com.stridelikeaboss.core.designsystem.component.WaitTone
import java.time.Duration
import java.time.Instant

/** A row of the Review queue: the review it opens and what its card shows. */
@Immutable
internal data class ReviewQueueRow(val id: String, val taskId: Int, val content: ReviewQueueCardContent) {
    /** Whether the tablet's workspace shows this row's review, the one of task [picked]. */
    fun isPicked(picked: Int?): Boolean = taskId == picked

    companion object {
        /** [review]'s row, its age counted up to [now]. */
        fun of(review: QueuedReview, now: Instant): ReviewQueueRow {
            val decision = review.decision
            val detail = decision.detail as? DecisionDetail.Review
            val waited = decision.since?.let { since -> Duration.between(since, now) }
            return ReviewQueueRow(
                id = decision.id,
                taskId = review.taskId,
                content = ReviewQueueCardContent(
                    identifier = decision.identifier.orEmpty(),
                    title = decision.title.orEmpty(),
                    priority = Priority.fromApi(decision.priority),
                    holdsUp = decision.holdsUp ?: 0,
                    agent = decision.agent?.let { name -> AgentAvatarContent(name) },
                    issue = detail?.firstFailedNote,
                    verdicts = detail?.verdicts.orEmpty().map(::verdictOf),
                    waited = waited,
                    waitTone = if (waited != null && waited >= LONG_WAIT) WaitTone.Long else WaitTone.Recent,
                    files = review.size?.files,
                    size = sizeLabel(review.size, decision)
                )
            )
        }

        /**
         * A review waiting this long is drawn as a long wait; the hour follows Stride's stuck
         * threshold, `@stuck_threshold_minutes` in lib/kanban/agents/roster.ex.
         */
        private val LONG_WAIT: Duration = Duration.ofHours(1)

        /**
         * A large change says so, and names where it may be approved by the action it offers:
         * the server leaves Approve out of a large change's actions on a phone.
         */
        private fun sizeLabel(size: ReviewChangeSize?, decision: Decision): ReviewSizeLabel? {
            if (size?.large != true) return null
            val offered = decision.actions
            return when {
                DecisionAction.APPROVE in offered -> ReviewSizeLabel.Large
                DecisionAction.REQUEST_CHANGES in offered -> ReviewSizeLabel.TooLargeForPhone
                else -> ReviewSizeLabel.LargeWithoutActions
            }
        }

        private fun verdictOf(verdict: DecisionVerdict): Verdict = Verdict(
            section = when (verdict.section) {
                DecisionSection.ACCEPTANCE_CRITERIA -> VerdictSection.AcceptanceCriteria
                DecisionSection.TESTING_STRATEGY -> VerdictSection.TestingStrategy
                DecisionSection.PATTERNS -> VerdictSection.Patterns
                DecisionSection.SECURITY_CONSIDERATIONS -> VerdictSection.SecurityConsiderations
            },
            state = when (verdict.passed) {
                true -> VerdictState.Passed
                false -> VerdictState.Failed
                null -> VerdictState.NotAssessed
            }
        )
    }
}
