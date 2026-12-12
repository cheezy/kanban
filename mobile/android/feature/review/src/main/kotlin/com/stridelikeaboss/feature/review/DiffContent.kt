package com.stridelikeaboss.feature.review

import androidx.annotation.StringRes
import androidx.compose.runtime.Immutable
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import com.stridelikeaboss.core.data.DiffLanguage
import com.stridelikeaboss.core.data.ReviewDiffLine
import com.stridelikeaboss.core.data.ReviewFileDiff
import com.stridelikeaboss.core.data.ReviewFileNote
import com.stridelikeaboss.core.data.ReviewedFile
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.DiffLineContent
import com.stridelikeaboss.core.designsystem.component.DiffLineKind
import com.stridelikeaboss.core.designsystem.component.HighlightClass
import com.stridelikeaboss.core.designsystem.component.HighlightedSpan
import java.util.Locale

/**
 * What the file screen shows of a [diff]: its header, the notes on the whole
 * file, and its lines with each anchored note under the line it names. A note
 * whose line is outside the diff belongs to the whole file.
 */
@Immutable
internal data class DiffContent(val diff: ReviewFileDiff) {
    /** The file's name, after its last slash, as the top bar shows it. */
    val name: String = diff.path.substringAfterLast('/')

    private val counts =
        ReviewFileRow(ReviewedFile(diff.index, diff.path, diff.additions, diff.deletions, diff.flagged))

    /** The language's name, or null for one this build does not know. */
    @StringRes
    val language: Int? = diff.language.label

    val isEmpty: Boolean = diff.lines.isEmpty()

    /** The server cut the diff at its cap. */
    val isCapped: Boolean = diff.truncated

    private val notes: List<DiffNote> = diff.notes.mapNotNull(DiffNote::of)

    /** The place of the line each note follows, by the note's position, or -1 for a note on the whole file. */
    private val places: List<Int> = notes.map { note ->
        note.line?.let { number -> diff.lines.indexOfFirst { line -> line.kind != REMOVED && line.new == number } }
            ?: -1
    }

    /** The notes shown above the diff: the unanchored ones and those whose line the diff does not show. */
    val fileNotes: List<DiffNote> = notes.filterIndexed { number, _ -> places[number] < 0 }

    /** The lines in order, each note after the line it names. */
    val rows: List<DiffRow> = diff.lines.flatMapIndexed { place, line ->
        listOf(DiffRow.Line(place, line.toContent())) +
            notes.indices.filter { number -> places[number] == place }
                .map { number -> DiffRow.Note(place, number, notes[number]) }
    }

    fun addedText(locale: Locale): String? = counts.addedText(locale)

    fun removedText(locale: Locale): String? = counts.removedText(locale)

    /** "3 lines added", which TalkBack reads for "+3". */
    val addedReading: ReviewText? = diff.additions?.let { added ->
        ReviewText(DesignR.plurals.review_lines_added, listOf(added), added)
    }

    val removedReading: ReviewText? = diff.deletions?.let { removed ->
        ReviewText(DesignR.plurals.review_lines_removed, listOf(removed), removed)
    }

    /** "Diff of greeting.ex", the code box's label. */
    val region: ReviewText = ReviewText(DesignR.string.diff_region, listOf(name))

    private companion object {
        const val REMOVED = "del"
    }
}

/** A row of the code box: a line, or a note under the line at [place]. */
@Immutable
internal sealed interface DiffRow {
    /** Unique within the file, for the list's keys. */
    val key: String

    data class Line(val place: Int, val content: DiffLineContent) : DiffRow {
        override val key: String get() = "line-$place"
    }

    data class Note(val place: Int, val number: Int, val note: DiffNote) : DiffRow {
        override val key: String get() = "note-$number"
    }
}

/** A reviewer's note, the server's text as sent, after [line] of the new file or on the whole file when null. */
@Immutable
internal data class DiffNote(val reviewer: DiffReviewer, val text: String, val line: Int?) {
    /** "Testing reviewer: the note", whose reviewer the screen shows in bold. */
    val label: ReviewText = ReviewText(DesignR.string.diff_note, listOf(ReviewText(reviewer.label), text))

    companion object {
        /** A note with no text has nothing to show; one the server could not anchor is the whole file's. */
        fun of(note: ReviewFileNote): DiffNote? = note.description?.takeIf { text -> text.isNotBlank() }?.let { text ->
            DiffNote(DiffReviewer.of(note.category), text, note.line.takeIf { note.anchored })
        }
    }
}

/** The review step that raised a note, from the issue's category, which reviewers write in the singular. */
internal enum class DiffReviewer(@param:StringRes val label: Int) {
    TESTING(DesignR.string.diff_note_testing),
    PATTERNS(DesignR.string.diff_note_patterns),
    PITFALLS(DesignR.string.diff_note_pitfalls),
    SECURITY(DesignR.string.diff_note_security),
    OTHER(DesignR.string.diff_note_reviewer);

    companion object {
        fun of(category: String?): DiffReviewer = when (category?.lowercase(Locale.ROOT)) {
            "testing" -> TESTING
            "pattern", "patterns" -> PATTERNS
            "pitfall", "pitfalls" -> PITFALLS
            "security" -> SECURITY
            else -> OTHER
        }
    }
}

/** [label] with its first [reviewer] in bold; the note itself stays plain text, never parsed as markup. */
internal fun boldReviewer(label: String, reviewer: String): AnnotatedString = buildAnnotatedString {
    val start = label.indexOf(reviewer)
    if (start < 0) {
        append(label)
        return@buildAnnotatedString
    }
    append(label.substring(0, start))
    withStyle(SpanStyle(fontWeight = FontWeight.SemiBold)) { append(reviewer) }
    append(label.substring(start + reviewer.length))
}

private val DiffLanguage.label: Int?
    get() = when (this) {
        DiffLanguage.ELIXIR -> DesignR.string.diff_language_elixir
        DiffLanguage.HEEX -> DesignR.string.diff_language_heex
        DiffLanguage.ERLANG -> DesignR.string.diff_language_erlang
        DiffLanguage.PLAIN -> DesignR.string.diff_language_plain
        DiffLanguage.OTHER -> null
    }

private fun ReviewDiffLine.toContent(): DiffLineContent = DiffLineContent(
    kind = DiffLineKind.fromApi(kind),
    oldNumber = old,
    newNumber = new,
    spans = spans.map { span -> HighlightedSpan(span.text, HighlightClass.fromApi(span.highlight)) }
)
