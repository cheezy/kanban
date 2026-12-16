package com.stridelikeaboss.feature.review

import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.data.ReviewConflict
import com.stridelikeaboss.core.data.ReviewSection
import com.stridelikeaboss.core.designsystem.R as DesignR
import java.time.OffsetDateTime

/** The review a request for changes is about, as the sheet names it and the server checks it. */
@Immutable
internal data class ChangesTarget(
    val taskId: Int,
    val identifier: String,
    val title: String,
    val agent: String?,
    val reviewRequestedAt: OffsetDateTime?,
    val findings: List<ChangesFinding>
)

/** A failed verdict's note, which a chip adds to the request. */
@Immutable
internal data class ChangesFinding(val section: ReviewSection, val note: String)

/** The review shown, as a request for changes names it: its failed verdicts with a note, tiles first. */
internal fun ReviewContent.changesTarget(): ChangesTarget {
    val pitfalls = review.verdicts.lastOrNull { verdict -> verdict.section == ReviewSection.PITFALLS }
        ?.let { verdict -> ReviewTile.of(verdict, null) }
    val findings = (tiles + listOfNotNull(pitfalls)).mapNotNull { tile ->
        tile.note?.let { note -> ChangesFinding(tile.section, note) }
    }
    return ChangesTarget(
        taskId = review.taskId,
        identifier = review.identifier,
        title = review.title,
        agent = review.agent,
        reviewRequestedAt = review.reviewRequestedAt,
        findings = findings
    )
}

/** A chip under the field: its label, the note it adds and whether a tap adds it. */
@Immutable
internal data class ChangesChip(val finding: ChangesFinding, val enabled: Boolean) {
    val label: ReviewText
        get() = ReviewText(DesignR.string.review_changes_add_finding, listOf(ReviewText(finding.section.label)))
}

/** Why a request for changes did not go through; the sheet stays open with the notes. */
internal enum class RequestChangesProblem(val message: Int) {
    NOTES_REFUSED(DesignR.string.review_changes_refused),
    NOT_ALLOWED(DesignR.string.now_not_allowed),
    FAILED(DesignR.string.now_action_failed)
}

/** Whether notes can be sent, by the server's rule for `notes`. */
internal enum class ChangesNotes {
    BLANK,
    TOO_LONG,
    UNSENDABLE,
    SENDABLE;

    companion object {
        /** Blank when nothing visible is left, too long past [MAX_CODEPOINTS], unsendable with a NUL. */
        fun of(text: String): ChangesNotes = when {
            text.contains(NUL) -> UNSENDABLE
            text.codePoints().allMatch(::invisible) -> BLANK
            text.codePointCount(0, text.length) > MAX_CODEPOINTS -> TOO_LONG
            else -> SENDABLE
        }

        /** The server's invisible set: whitespace, separators, controls, formats and marks. */
        private fun invisible(codePoint: Int): Boolean =
            Character.isWhitespace(codePoint) || Character.getType(codePoint).toByte() in INVISIBLE_TYPES

        const val MAX_CODEPOINTS = 10_000
        private const val NUL = '\u0000'
        private val INVISIBLE_TYPES = setOf(
            Character.SPACE_SEPARATOR,
            Character.LINE_SEPARATOR,
            Character.PARAGRAPH_SEPARATOR,
            Character.CONTROL,
            Character.FORMAT,
            Character.NON_SPACING_MARK,
            Character.ENCLOSING_MARK,
            Character.COMBINING_SPACING_MARK
        )
    }
}

/** The Request changes sheet: closed while [target] is null; the notes are kept while it is open or dismissed. */
@Immutable
internal data class RequestChangesUiState(
    val target: ChangesTarget? = null,
    val text: String = "",
    val sending: Boolean = false,
    val problem: RequestChangesProblem? = null,
    val planRequired: Boolean = false,
    val online: Boolean = true
) {
    val open: Boolean get() = target != null

    /** The text without the blank space around it, which is what is sent. */
    val sentNotes: String get() = text.trim()

    val notes: ChangesNotes get() = ChangesNotes.of(sentNotes)

    val canSend: Boolean get() = open && online && !sending && notes == ChangesNotes.SENDABLE

    val canDismiss: Boolean get() = !sending

    val readOnly: Boolean get() = sending

    val chips: List<ChangesChip>
        get() = target?.findings.orEmpty().map { finding ->
            ChangesChip(finding, enabled = !sending && !text.contains(finding.note))
        }

    /** The line under the chips: notes the server would refuse, why the last send failed, or offline. */
    val message: ChangesLine?
        get() = when {
            notes == ChangesNotes.TOO_LONG -> ChangesLine(DesignR.string.review_changes_too_long, warns = true)
            notes == ChangesNotes.UNSENDABLE -> ChangesLine(DesignR.string.review_changes_refused, warns = true)
            problem != null -> ChangesLine(problem.message, warns = true)
            !online -> ChangesLine(DesignR.string.now_needs_connection, warns = false)
            else -> null
        }

    val footnote: ReviewText?
        get() = target?.let { shown ->
            shown.agent?.let { agent -> ReviewText(DesignR.string.review_changes_footnote, listOf(agent)) }
                ?: ReviewText(DesignR.string.review_changes_footnote_no_agent)
        }
}

/** The sheet's one line above the footnote; [warns] draws it in the blocked status ink. */
@Immutable
internal data class ChangesLine(val message: Int, val warns: Boolean)

/** How a sent request for changes ended for the review behind the sheet. */
internal sealed interface ChangesOutcome {
    val taskId: Int

    data class Sent(override val taskId: Int, val notice: ChangesRequestedNotice) : ChangesOutcome

    data class Conflict(override val taskId: Int, val conflict: ReviewConflict) : ChangesOutcome

    data class Gone(override val taskId: Int) : ChangesOutcome
}

/** The Changes requested toast, naming the task and the agent who picks the changes up. */
@Immutable
internal data class ChangesRequestedNotice(val identifier: String, val agent: String?) {
    val text: ReviewText
        get() = agent?.let { name -> ReviewText(DesignR.string.review_changes_sent, listOf(identifier, name)) }
            ?: ReviewText(DesignR.string.review_changes_sent_no_agent, listOf(identifier))
}
