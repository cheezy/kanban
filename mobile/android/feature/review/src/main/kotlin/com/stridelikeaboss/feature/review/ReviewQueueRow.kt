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
import java.time.Duration
import java.time.Instant

/** A row of the Review queue: the review it opens and what its card shows. */
@Immutable
internal data class ReviewQueueRow(val id: String, val taskId: Int, val content: ReviewQueueCardContent) {
    companion object {
        /** [review]'s row, its age counted up to [now]. */
        fun of(review: QueuedReview, now: Instant): ReviewQueueRow {
            val decision = review.decision
            val detail = decision.detail as? DecisionDetail.Review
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
                    waited = decision.since?.let { since -> Duration.between(since, now) },
                    files = review.size?.files,
                    size = sizeLabel(review.size, decision)
                )
            )
        }

        /**
         * A large change says so. The server leaves Approve out of a large change's actions
         * on a phone but still offers Request changes, so a row offering the one without the
         * other says where to approve it.
         */
        private fun sizeLabel(size: ReviewChangeSize?, decision: Decision): ReviewSizeLabel? {
            if (size?.large != true) return null
            val offered = decision.actions
            val phoneOnlyRejects = DecisionAction.REQUEST_CHANGES in offered && DecisionAction.APPROVE !in offered
            return if (phoneOnlyRejects) ReviewSizeLabel.TooLargeForPhone else ReviewSizeLabel.Large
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
