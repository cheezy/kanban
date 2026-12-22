package com.stridelikeaboss.feature.review

import android.icu.text.DecimalFormatSymbols
import android.icu.text.MeasureFormat
import android.icu.util.Measure
import android.icu.util.MeasureUnit
import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.data.Review
import com.stridelikeaboss.core.data.ReviewCriteria
import com.stridelikeaboss.core.data.ReviewCriterion
import com.stridelikeaboss.core.data.ReviewSection
import com.stridelikeaboss.core.data.ReviewVerdictResult
import com.stridelikeaboss.core.data.ReviewedFile
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.AgentAvatarContent
import com.stridelikeaboss.core.designsystem.component.Priority
import com.stridelikeaboss.core.designsystem.component.Verdict
import com.stridelikeaboss.core.designsystem.component.VerdictSection
import com.stridelikeaboss.core.designsystem.component.VerdictState
import com.stridelikeaboss.core.designsystem.component.narrowAndList
import java.text.NumberFormat
import java.util.Locale

/**
 * What the Review screen shows of a [review], verdicts first, as the iOS
 * app's `ReviewContent` reads it. The texts that need the reader's locale
 * are functions of it, so the composables format nothing.
 */
@Immutable
internal data class ReviewContent(val review: Review) {
    val priority: Priority? = Priority.fromApi(review.priority)

    val agent: AgentAvatarContent? = review.agent?.let { name -> AgentAvatarContent(name) }

    /** The tiles in the design's order; pitfalls has its own row under the checks. */
    val tiles: List<ReviewTile> = TILE_SECTIONS.mapNotNull { section ->
        review.verdicts.lastOrNull { verdict -> verdict.section == section }?.let { verdict ->
            ReviewTile.of(verdict, review.criteria.takeIf { section == ReviewSection.ACCEPTANCE_CRITERIA })
        }
    }

    val passed: Int = tiles.count { tile -> tile.state == VerdictState.Passed }

    /** The tiles two to a row as the design's grid lays them out, or one to a row in [oneColumn]. */
    fun tileRows(oneColumn: Boolean): List<ReviewTileRow> =
        tiles.chunked(if (oneColumn) 1 else TILES_PER_ROW).map { row ->
            ReviewTileRow(row, fillers = if (oneColumn) 0 else TILES_PER_ROW - row.size)
        }

    val failedNotes: List<String> = tiles.mapNotNull { tile -> tile.note }

    /** The pitfalls verdict as a pill, or null when the reviewer gave none. */
    val pitfalls: Verdict? = review.verdicts.lastOrNull { verdict -> verdict.section == ReviewSection.PITFALLS }
        ?.let { verdict -> Verdict(VerdictSection.Pitfalls, VerdictState.fromApi(verdict.status)) }

    /** The files, flagged ones first and each group in the server's order. */
    val files: List<ReviewFileRow> = review.files.sortedBy { file -> !file.flagged }.map(::ReviewFileRow)

    /** Whether the files header says flagged files come first. */
    val hasFlaggedFiles: Boolean get() = review.files.any { file -> file.flagged }

    /** The sections in the design's order (§6.4); the checks always show. */
    val sections: List<ReviewSectionKind> = buildList {
        if (review.summary != null) add(ReviewSectionKind.SUMMARY)
        if (tiles.isNotEmpty()) add(ReviewSectionKind.VERDICTS)
        add(ReviewSectionKind.CHECKS)
        if (files.isNotEmpty()) add(ReviewSectionKind.FILES)
    }

    /** The acceptance criteria's lines; one with no text draws no line, though the reviewer's count holds it. */
    val criteria: List<CriterionLine> =
        review.criterionLines.filter { line -> line.text.isNotBlank() }.map(CriterionLine::of)

    /** The tablet spec's sections: the screen's, with the criteria before the verdicts that sum them up. */
    val specSections: List<SpecSection> = buildList {
        if (review.summary != null) add(SpecSection.SUMMARY)
        if (criteria.isNotEmpty()) add(SpecSection.CRITERIA)
        if (tiles.isNotEmpty()) add(SpecSection.VERDICTS)
        add(SpecSection.CHECKS)
        if (files.isNotEmpty()) add(SpecSection.FILES)
    }

    /** "4 of 4 met" of the criteria the reviewer marked, or null when none is marked. */
    fun criteriaMetText(locale: Locale): ReviewText? = review.criteria?.metText(locale)

    /** "3 of 4 passed", the passed count in the locale's digits. */
    fun passedText(locale: Locale): ReviewText {
        val count = NumberFormat.getIntegerInstance(locale).format(passed.toLong())
        return ReviewText(DesignR.plurals.review_passed, listOf(count, tiles.size), tiles.size)
    }

    /** Whether a line divides project checks from the pitfalls row above it. */
    val checksDivided: Boolean get() = pitfalls != null

    val filesText: ReviewText get() = ReviewText(DesignR.plurals.review_files, listOf(files.size), files.size)

    val pitfallsText: ReviewText?
        get() = pitfalls?.let { verdict -> ReviewText(verdict.state.word) }

    /** "holds up W2702, W2703" in the locale's narrow list, or null when it holds up nothing. */
    fun holdsUpText(locale: Locale): ReviewText? = review.holdsUp.takeIf { it.isNotEmpty() }
        ?.let { held -> ReviewText(DesignR.string.review_holds_up, listOf(narrowAndList(held, locale))) }

    /**
     * The time it took and the goal, each left out when the server sent none,
     * after the agent's name in ink-2 as " · 38 min · G12 Title", or alone
     * when there is no agent.
     */
    fun detailsText(locale: Locale): ReviewText? {
        val time = review.minutesSpent?.takeIf {
            it >= 0
        }?.let { minutes -> ReviewText.verbatim(duration(minutes, locale)) }
        // The goal's identifier and title, as the board draws them; both are the server's text.
        val goal = review.goal?.let { label -> ReviewText.verbatim("${label.identifier} ${label.title}") }
        val details = listOfNotNull(time, goal).parts() ?: return null
        return review.agent?.let { ReviewText(DesignR.string.review_parts, listOf(ReviewText.verbatim(""), details)) }
            ?: details
    }

    fun checksResult(): ReviewResult {
        val checks = review.projectChecks
        return when {
            checks.notMet > 0 ->
                ReviewResult(
                    ReviewText(DesignR.plurals.review_not_met, listOf(checks.notMet), checks.notMet),
                    ReviewTone.BLOCKED
                )

            checks.met > 0 -> ReviewResult(ReviewText(DesignR.string.review_all_passed), ReviewTone.DONE)

            else -> ReviewResult(ReviewText(DesignR.string.now_attempt_not_reported), ReviewTone.QUIET)
        }
    }

    fun securityResult(): ReviewResult {
        val found = review.securityFindings
        val parts = listOfNotNull(
            count(DesignR.plurals.review_findings_critical, found.critical),
            count(DesignR.plurals.review_findings_important, found.important),
            count(DesignR.plurals.review_findings_minor, found.minor)
        ).parts() ?: return ReviewResult(ReviewText(DesignR.string.review_no_findings), ReviewTone.DONE)
        return ReviewResult(parts, if (found.critical + found.important > 0) ReviewTone.BLOCKED else ReviewTone.DOING)
    }

    /** The board draws every exploratory value in the regular `ink-2`, whatever it found. */
    fun exploratoryResult(): ReviewResult {
        val count = review.exploratory.count
        val text = when (count) {
            null -> ReviewText(DesignR.string.review_see_notes_on_web)
            0 -> ReviewText(DesignR.string.review_no_findings)
            else -> ReviewText(DesignR.plurals.review_findings, listOf(count), count)
        }
        return ReviewResult(text, ReviewTone.QUIET, strong = false)
    }

    private companion object {
        const val TILES_PER_ROW = 2

        val TILE_SECTIONS = listOf(
            ReviewSection.ACCEPTANCE_CRITERIA,
            ReviewSection.TESTING_STRATEGY,
            ReviewSection.PATTERNS,
            ReviewSection.SECURITY_CONSIDERATIONS
        )

        fun count(resource: Int, count: Int): ReviewText? =
            count.takeIf { it > 0 }?.let { ReviewText(resource, listOf(count), count) }

        /** "38 min" or "1 hr, 12 min", in the locale's short units. */
        fun duration(minutes: Int, locale: Locale): String {
            val hours = minutes / MINUTES_PER_HOUR
            val rest = minutes % MINUTES_PER_HOUR
            val measures = listOfNotNull(
                Measure(hours, MeasureUnit.HOUR).takeIf { hours > 0 },
                Measure(rest, MeasureUnit.MINUTE).takeIf { rest > 0 || hours == 0 }
            )
            return MeasureFormat.getInstance(
                locale,
                MeasureFormat.FormatWidth.SHORT
            ).formatMeasures(*measures.toTypedArray())
        }

        const val MINUTES_PER_HOUR = 60
    }
}

/** The parts read one after another through `review_parts`, or null when there are none. */
private fun List<ReviewText>.parts(): ReviewText? =
    reduceOrNull { first, second -> ReviewText(DesignR.string.review_parts, listOf(first, second)) }

/** The word a verdict pill shows on its own. */
internal val VerdictState.word: Int
    get() = when (this) {
        VerdictState.Passed -> DesignR.string.review_verdict_passed
        VerdictState.Failed -> DesignR.string.review_verdict_failed
        VerdictState.NotAssessed -> DesignR.string.review_verdict_not_assessed
    }

/** Which section of the screen shows. */
internal enum class ReviewSectionKind {
    SUMMARY,
    VERDICTS,
    CHECKS,
    FILES
}

/** Which section of the tablet's spec shows. */
internal enum class SpecSection {
    SUMMARY,
    CRITERIA,
    VERDICTS,
    CHECKS,
    FILES
}

/** One acceptance criterion and what the reviewer marked it, not assessed when the server's status says neither. */
@Immutable
internal data class CriterionLine(val text: String, val state: VerdictState) {
    /** The status in words, which the board says with its icon alone. */
    val word: ReviewText
        get() = ReviewText(
            when (state) {
                VerdictState.Passed -> DesignR.string.review_criterion_met
                VerdictState.Failed -> DesignR.string.review_criterion_not_met
                VerdictState.NotAssessed -> DesignR.string.review_verdict_not_assessed
            }
        )

    companion object {
        fun of(criterion: ReviewCriterion): CriterionLine = CriterionLine(
            criterion.text,
            when (criterion.status) {
                "met" -> VerdictState.Passed
                "not_met" -> VerdictState.Failed
                else -> VerdictState.NotAssessed
            }
        )
    }
}

/** A result's colour: the done, blocked or doing ink, or the quiet one. */
internal enum class ReviewTone {
    DONE,
    BLOCKED,
    DOING,
    QUIET
}

/** A check's result as its row shows it; a [strong] one in the board's weight 500, the exploratory one in the regular. */
@Immutable
internal data class ReviewResult(val text: ReviewText, val tone: ReviewTone, val strong: Boolean = true)

/** One row of verdict tiles, and the empty slots that keep a lone tile at half the width. */
@Immutable
internal data class ReviewTileRow(val tiles: List<ReviewTile>, val fillers: Int)

/** One verdict tile; [note] is kept only on a failed tile, and [criteria] only on the acceptance one. */
@Immutable
internal data class ReviewTile(
    val section: ReviewSection,
    val state: VerdictState,
    val note: String?,
    val criteria: ReviewCriteria?
) {
    val name: ReviewText get() = ReviewText(section.label)

    /** "4/4": the criteria met of those marked, in the locale's digits. */
    private fun criteriaText(locale: Locale): ReviewText? = criteria?.let { counted ->
        ReviewText(DesignR.string.review_criteria_count, listOf(number(counted.met, locale), counted.count))
    }

    /** The tile's one label, "Acceptance 4/4", as the board's `.vtile` writes it. */
    fun label(locale: Locale): ReviewText =
        criteriaText(locale)?.let { counted -> ReviewText(DesignR.string.review_tile_label, listOf(name, counted)) }
            ?: name

    /** What TalkBack reads: the verdict as a sentence, then the criteria met. */
    fun reading(locale: Locale): ReviewText {
        val verdict = ReviewText(state.sentence, listOf(name))
        return listOfNotNull(verdict, criteria?.metText(locale)).parts() ?: verdict
    }

    companion object {
        fun of(verdict: ReviewVerdictResult, criteria: ReviewCriteria?): ReviewTile {
            val state = VerdictState.fromApi(verdict.status)
            val note = verdict.note?.takeIf { state == VerdictState.Failed && it.isNotBlank() }
            return ReviewTile(verdict.section, state, note, criteria)
        }
    }
}

/** A changed file's row; it opens only when the server stored its diff. */
@Immutable
internal data class ReviewFileRow(val file: ReviewedFile) {
    val opens: Boolean get() = file.index != null

    /** Whether the file at [path] beside the spec is this row's. */
    fun isShown(path: String?): Boolean = path == file.path

    /** The counts show only for a file that opens. */
    val showsCounts: Boolean get() = opens

    fun addedText(locale: Locale): String? = file.additions?.takeIf { showsCounts }
        ?.let { added -> DecimalFormatSymbols.getInstance(locale).plusSignString + number(added, locale) }

    /** "−2", with the design's minus sign (U+2212), which a number format does not give. */
    fun removedText(locale: Locale): String? =
        file.deletions?.takeIf { showsCounts }?.let { removed -> MINUS + number(removed, locale) }

    /** What TalkBack reads: flagged, the file in its folder, then its lines in words. */
    fun reading(): ReviewText {
        val slash = file.path.lastIndexOf('/')
        val place = if (slash < 0) {
            ReviewText.verbatim(file.path)
        } else {
            ReviewText(
                DesignR.string.review_file_in,
                listOf(file.path.substring(slash + 1), file.path.substring(0, slash))
            )
        }
        return listOfNotNull(
            ReviewText(DesignR.string.review_flagged).takeIf { file.flagged },
            place,
            file.additions?.takeIf {
                showsCounts
            }?.let { ReviewText(DesignR.plurals.review_lines_added, listOf(it), it) },
            file.deletions?.takeIf {
                showsCounts
            }?.let { ReviewText(DesignR.plurals.review_lines_removed, listOf(it), it) }
        ).parts() ?: place
    }

    private companion object {
        const val MINUS = "−"
    }
}

private fun ReviewCriteria.metText(locale: Locale): ReviewText =
    ReviewText(DesignR.plurals.review_criteria_met, listOf(number(met, locale), count), count)

private fun number(value: Int, locale: Locale): String = NumberFormat.getIntegerInstance(locale).format(value)

internal val ReviewSection.label: Int
    get() = when (this) {
        ReviewSection.ACCEPTANCE_CRITERIA -> DesignR.string.verdict_section_acceptance_criteria
        ReviewSection.TESTING_STRATEGY -> DesignR.string.verdict_section_testing_strategy
        ReviewSection.PATTERNS -> DesignR.string.verdict_section_patterns
        ReviewSection.PITFALLS -> DesignR.string.verdict_section_pitfalls
        ReviewSection.SECURITY_CONSIDERATIONS -> DesignR.string.verdict_section_security_considerations
    }

private val VerdictState.sentence: Int
    get() = when (this) {
        VerdictState.Passed -> DesignR.string.verdict_passed
        VerdictState.Failed -> DesignR.string.verdict_failed
        VerdictState.NotAssessed -> DesignR.string.verdict_not_assessed
    }
