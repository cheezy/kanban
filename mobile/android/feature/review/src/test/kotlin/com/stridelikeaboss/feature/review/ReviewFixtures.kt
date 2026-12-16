package com.stridelikeaboss.feature.review

import com.stridelikeaboss.core.data.CachedReview
import com.stridelikeaboss.core.data.DecisionError
import com.stridelikeaboss.core.data.Review
import com.stridelikeaboss.core.data.ReviewCriteria
import com.stridelikeaboss.core.data.ReviewExploratoryResult
import com.stridelikeaboss.core.data.ReviewFindings
import com.stridelikeaboss.core.data.ReviewGoalLabel
import com.stridelikeaboss.core.data.ReviewLoad
import com.stridelikeaboss.core.data.ReviewProjectChecks
import com.stridelikeaboss.core.data.ReviewSection
import com.stridelikeaboss.core.data.ReviewSize
import com.stridelikeaboss.core.data.ReviewSource
import com.stridelikeaboss.core.data.ReviewVerdictResult
import com.stridelikeaboss.core.data.ReviewedFile
import java.time.Instant
import java.time.OffsetDateTime
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow

/** The review the AndroidReview board draws: three of four verdicts passed, one flagged file of six. */
internal object Reviews {
    const val TASK_ID = 2701
    const val FINGERPRINT = "3f9a1c0e6b2d4f8a"
    const val FILES_VERSION = "v1-2026-12-11T09:30:00Z"
    const val FAILED_NOTE = "The member query sits in the LiveView, not the Organizations context."

    val seatCount: Review = Review(
        taskId = TASK_ID,
        identifier = "W2701",
        title = "Add seat count to org admin page",
        priority = "critical",
        agent = "Claude",
        minutesSpent = 38,
        goal = ReviewGoalLabel("G470", "Paying organizations"),
        summary = "Shows the seats used and the seats left on the admin page, from the Organizations context.",
        verdicts = listOf(
            ReviewVerdictResult(ReviewSection.ACCEPTANCE_CRITERIA, "passed", null),
            ReviewVerdictResult(ReviewSection.TESTING_STRATEGY, "passed", null),
            ReviewVerdictResult(ReviewSection.PATTERNS, "failed", FAILED_NOTE),
            ReviewVerdictResult(ReviewSection.PITFALLS, "passed", null),
            ReviewVerdictResult(ReviewSection.SECURITY_CONSIDERATIONS, "passed", null)
        ),
        criteria = ReviewCriteria(met = 4, count = 4),
        securityFindings = ReviewFindings(critical = 0, important = 0, minor = 0),
        projectChecks = ReviewProjectChecks(met = 5, notMet = 0, notApplicable = 1),
        exploratory = ReviewExploratoryResult(count = null, seeNotesOnWeb = true),
        files = listOf(
            file(0, "lib/kanban_web/live/org_live/admin.ex", 11, 2, flagged = false),
            file(1, "lib/kanban/organizations.ex", 24, 0, flagged = false),
            file(2, "lib/kanban_web/live/org_live/admin.html.heex", 9, 3, flagged = true),
            file(3, "test/kanban/organizations_test.exs", 41, 0, flagged = false),
            file(4, "priv/gettext/de/LC_MESSAGES/default.po", 6, 0, flagged = false),
            file(null, "priv/static/images/seats.png", null, null, flagged = false)
        ),
        filesVersion = FILES_VERSION,
        reviewFingerprint = FINGERPRINT,
        approvableHere = true,
        holdsUp = listOf("W2702", "W2703"),
        reviewRequestedAt = OffsetDateTime.parse("2026-12-11T09:30:00Z"),
        size = ReviewSize(files = 6, filesUnknown = false, changedLines = 96)
    )

    /** The same review grown past what a phone may approve, as the AndroidLarge board draws it. */
    val large: Review = seatCount.copy(
        approvableHere = false,
        size = ReviewSize(files = 31, filesUnknown = false, changedLines = 2140)
    )

    /** The large review whose files the server could not count, so the guard shows its lines alone. */
    val largeFilesUnknown: Review = large.copy(size = ReviewSize(files = 0, filesUnknown = true, changedLines = 2140))

    /** The review sent back for review after the phone's 422, judged again from its new time. */
    val resubmitted: Review = seatCount.copy(reviewRequestedAt = OffsetDateTime.parse("2026-12-12T08:00:00Z"))

    /** The same review where the organization stores no diffs, so no file has an index. */
    val noDiffs: Review = seatCount.copy(
        files = seatCount.files.map { reviewed -> reviewed.copy(index = null, additions = null, deletions = null) }
    )

    fun file(index: Int?, path: String, added: Int?, removed: Int?, flagged: Boolean): ReviewedFile =
        ReviewedFile(index = index, path = path, additions = added, deletions = removed, flagged = flagged)
}

/** A [ReviewSource] whose answers, cache and network a test drives. */
internal class FakeReviewSource : ReviewSource {
    var loads = 0
        private set

    /** What each load answers; a test swaps it to hold an answer back, fail or answer 404. */
    var answer: suspend () -> Answer = { Answer.Shown(Reviews.seatCount, NOW) }

    /** Whether each answer handed to the screen was shown. */
    val shown = mutableListOf<Boolean>()
    var saved: CachedReview? = null
    val network = MutableStateFlow(true)

    override suspend fun load(taskId: Int, show: (Review, Instant) -> Boolean): ReviewLoad {
        loads += 1
        return when (val next = answer()) {
            is Answer.Shown -> {
                shown += show(next.review, next.fetchedAt)
                ReviewLoad.Loaded
            }

            Answer.Gone -> {
                saved = null
                ReviewLoad.Gone
            }

            is Answer.Fail -> ReviewLoad.Failed(next.error)
        }
    }

    override suspend fun cached(taskId: Int): CachedReview? = saved

    override fun online(): Flow<Boolean> = network

    /** Holds the next load's answer until the test sends one through the returned gate. */
    fun holdNext(): CompletableDeferred<Answer> {
        val gate = CompletableDeferred<Answer>()
        answer = { gate.await() }
        return gate
    }

    sealed interface Answer {
        data class Shown(val review: Review, val fetchedAt: Instant) : Answer

        data object Gone : Answer

        data class Fail(val error: DecisionError) : Answer
    }
}
