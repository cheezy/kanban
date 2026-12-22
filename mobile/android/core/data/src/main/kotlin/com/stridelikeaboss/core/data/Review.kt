package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.generated.models.ReviewConflict as ConflictBody
import com.stridelikeaboss.core.network.generated.models.ReviewDetailResponse
import com.stridelikeaboss.core.network.generated.models.ReviewExploratory
import com.stridelikeaboss.core.network.generated.models.ReviewState.ReviewStatus as ConflictStatus
import com.stridelikeaboss.core.network.generated.models.ReviewVerdict
import com.stridelikeaboss.core.network.strideJson
import java.time.Instant
import java.time.OffsetDateTime
import kotlinx.serialization.SerializationException

/**
 * A review as the Review screen reads it, from `GET /api/me/reviews/:id`. The
 * texts are the server's, shown as sent: the summary is never parsed as
 * Markdown or links, and the agent's completion notes are not part of it.
 */
public data class Review(
    val taskId: Int,
    val identifier: String,
    val title: String,
    val priority: String?,
    val agent: String?,
    val minutesSpent: Int?,
    val goal: ReviewGoalLabel?,
    val summary: String?,
    val verdicts: List<ReviewVerdictResult>,
    val criteria: ReviewCriteria?,
    val securityFindings: ReviewFindings,
    val projectChecks: ReviewProjectChecks,
    val exploratory: ReviewExploratoryResult,
    val files: List<ReviewedFile>,
    val filesVersion: String,
    val reviewFingerprint: String,
    val approvableHere: Boolean,
    val holdsUp: List<String>,
    /** When the task last entered Review, which an approval is bound to; null for a task from before the stamp. */
    val reviewRequestedAt: OffsetDateTime?,
    val size: ReviewSize,
    /** The acceptance criteria in the server's order, the ones the reviewer left unmarked too. */
    val criterionLines: List<ReviewCriterion> = emptyList()
)

/** One acceptance criterion; [status] is the server's value, null when the reviewer marked none. */
public data class ReviewCriterion(val text: String, val status: String?)

/** How big the change is: its files, unless the server could not count them, and its changed lines. */
public data class ReviewSize(val files: Int, val filesUnknown: Boolean, val changedLines: Int)

/** The goal a review's task belongs to. */
public data class ReviewGoalLabel(val identifier: String, val title: String)

/** A reviewer's verdict on one section; [note] is the server's text, null when it sent none. */
public data class ReviewVerdictResult(val section: ReviewSection, val status: String?, val note: String?)

/** The sections a reviewer judges; a section this app does not know is left out. */
public enum class ReviewSection {
    ACCEPTANCE_CRITERIA,
    TESTING_STRATEGY,
    PATTERNS,
    PITFALLS,
    SECURITY_CONSIDERATIONS
}

/** How many acceptance criteria the reviewer marked met, of those it marked at all. */
public data class ReviewCriteria(val met: Int, val count: Int)

/** The security review's findings by severity, each 0 or more. */
public data class ReviewFindings(val critical: Int, val important: Int, val minor: Int)

/** The project checks the review counted, each 0 or more. */
public data class ReviewProjectChecks(val met: Int, val notMet: Int, val notApplicable: Int)

/** The exploratory testing: a finding count, or a note that its notes are only on the web. */
public data class ReviewExploratoryResult(val count: Int?, val seeNotesOnWeb: Boolean)

/** A changed file; [index] is null when the server stored no diff for it, so it cannot open. */
public data class ReviewedFile(
    val index: Int?,
    val path: String,
    val additions: Int?,
    val deletions: Int?,
    val flagged: Boolean
)

/** What the cache kept of a review and when it was fetched. */
public data class CachedReview(val review: Review, val fetchedAt: Instant)

/** Why a decision on a review was refused with a 409. */
public sealed interface ReviewConflict {
    /** Someone else decided it: [by] and [at] are null when the server did not say. */
    public data class AlreadyDecided(val by: String?, val decision: ReviewOutcome?, val at: Instant?) : ReviewConflict

    /** The agent sent a new version, or the task changed, since the review was loaded. */
    public data object Resubmitted : ReviewConflict

    public companion object {
        /** The conflict a 409's [body] names, or null when the body is not a review conflict. */
        internal fun fromBody(body: String?): ReviewConflict? {
            if (body == null) return null
            val conflict = try {
                strideJson.decodeFromString(ConflictBody.serializer(), body)
            } catch (_: SerializationException) {
                return null
            } catch (_: IllegalArgumentException) {
                return null
            }
            return conflict.toConflict()
        }
    }
}

/** How someone else decided a review. */
public enum class ReviewOutcome {
    APPROVED,
    CHANGES_REQUESTED,
    OTHER
}

internal fun ConflictBody.toConflict(): ReviewConflict = when (error) {
    ConflictBody.Error.already_decided -> ReviewConflict.AlreadyDecided(
        by = review.reviewedBy?.takeIf { name -> name.isNotBlank() },
        decision = review.reviewStatus?.toOutcome(),
        at = review.reviewedAt?.toInstant()
    )

    else -> ReviewConflict.Resubmitted
}

private fun ConflictStatus.toOutcome(): ReviewOutcome? = when (this) {
    ConflictStatus.approved -> ReviewOutcome.APPROVED
    ConflictStatus.changes_requested -> ReviewOutcome.CHANGES_REQUESTED
    ConflictStatus.rejected, ConflictStatus.unknown_default_open_api -> ReviewOutcome.OTHER
    ConflictStatus.pending -> null
}

/** The review as the app shows it. */
public fun ReviewDetailResponse.toReview(): Review {
    val detail = data
    val task = detail.task
    return Review(
        taskId = task.id,
        identifier = task.identifier,
        title = task.title,
        priority = task.priority.value,
        agent = task.completedByAgent,
        minutesSpent = task.timeSpentMinutes,
        goal = task.goal?.let { goal -> ReviewGoalLabel(goal.identifier, goal.title) },
        summary = detail.summary,
        verdicts = detail.verdicts.mapNotNull { verdict -> verdict.toResult() },
        criteria = detail.acceptanceCriteria.mapNotNull { criterion -> criterion.status }.takeIf { it.isNotEmpty() }
            ?.let { statuses ->
                ReviewCriteria(met = statuses.count { status -> status == MET }, count = statuses.size)
            },
        securityFindings = detail.securityFindings.let { found ->
            ReviewFindings(found.critical.atLeastZero(), found.important.atLeastZero(), found.minor.atLeastZero())
        },
        projectChecks = detail.projectChecks.let { checks ->
            ReviewProjectChecks(
                checks.met.atLeastZero(),
                checks.notMet.atLeastZero(),
                checks.notApplicable.atLeastZero()
            )
        },
        exploratory = ReviewExploratoryResult(
            count = detail.exploratory.count?.atLeastZero(),
            seeNotesOnWeb = detail.exploratory.note == ReviewExploratory.Note.see_notes_on_web
        ),
        files = detail.files.map { file ->
            ReviewedFile(file.index, file.path, file.additions, file.deletions, file.flagged)
        },
        filesVersion = detail.filesVersion,
        reviewFingerprint = detail.reviewFingerprint,
        approvableHere = detail.approvableHere,
        holdsUp = detail.holdsUp.map { held -> held.identifier },
        reviewRequestedAt = detail.reviewRequestedAt,
        size = detail.propertySize.let { size ->
            ReviewSize(size.files.atLeastZero(), size.filesUnknown, size.changedLines.atLeastZero())
        },
        criterionLines = detail.acceptanceCriteria.map { line ->
            ReviewCriterion(line.criterion.orEmpty(), line.status)
        }
    )
}

private fun ReviewVerdict.toResult(): ReviewVerdictResult? {
    val known = when (section) {
        ReviewVerdict.Section.acceptance_criteria -> ReviewSection.ACCEPTANCE_CRITERIA
        ReviewVerdict.Section.testing_strategy -> ReviewSection.TESTING_STRATEGY
        ReviewVerdict.Section.patterns -> ReviewSection.PATTERNS
        ReviewVerdict.Section.pitfalls -> ReviewSection.PITFALLS
        ReviewVerdict.Section.security_considerations -> ReviewSection.SECURITY_CONSIDERATIONS
        ReviewVerdict.Section.unknown_default_open_api -> return null
    }
    return ReviewVerdictResult(known, status?.value, note)
}

private fun Int.atLeastZero(): Int = coerceAtLeast(0)

private const val MET = "met"
