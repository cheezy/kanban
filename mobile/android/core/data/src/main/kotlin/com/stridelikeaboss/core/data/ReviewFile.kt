package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.generated.models.ReviewFileDiff as FileBody
import com.stridelikeaboss.core.network.generated.models.ReviewFileDiffResponse
import com.stridelikeaboss.core.network.generated.models.ReviewFileNote as NoteBody
import java.time.Instant

/**
 * A changed file of a review as the file screen reads it, from
 * `GET /api/me/reviews/:id/files/:index`. The lines and notes are the
 * server's text, shown as sent: nothing in them is run, linked or parsed.
 */
public data class ReviewFileDiff(
    val index: Int,
    val path: String,
    val language: DiffLanguage,
    val fileCount: Int,
    val additions: Int?,
    val deletions: Int?,
    val truncated: Boolean,
    val flagged: Boolean,
    val lines: List<ReviewDiffLine>,
    val notes: List<ReviewFileNote>,
    val filesVersion: String
)

/** The language the server highlighted a file as; [OTHER] is one this build does not know. */
public enum class DiffLanguage {
    ELIXIR,
    HEEX,
    ERLANG,
    PLAIN,
    OTHER
}

/** A diff line; [kind] and each span's class are the API's words ("add", "keyword"), which the design system maps. */
public data class ReviewDiffLine(val kind: String, val old: Int?, val new: Int?, val spans: List<ReviewDiffSpan>)

/** A run of a line's text with the class the server's highlighter gave it. */
public data class ReviewDiffSpan(val text: String, val highlight: String)

/** A reviewer's note; [line] is the new file's line it belongs after while [anchored], else the whole file's. */
public data class ReviewFileNote(
    val line: Int?,
    val anchored: Boolean,
    val severity: String?,
    val category: String?,
    val description: String?
)

/** Which file a screen asks for: its place in the review's stored diffs at [filesVersion], and its path. */
public data class ReviewFileTarget(val taskId: Int, val index: Int, val filesVersion: String, val path: String)

/** Where a 409 found the file again: its new [target] and the reloaded review's files. */
public data class ReviewFileMove(val target: ReviewFileTarget, val files: List<ReviewedFile>)

/** A file the server sent, when it was fetched, and where it moved to when a 409 moved it. */
public data class ShownReviewFile(val diff: ReviewFileDiff, val fetchedAt: Instant, val moved: ReviewFileMove?)

/** What the cache kept of a file and when it was fetched. */
public data class CachedReviewFile(val diff: ReviewFileDiff, val fetchedAt: Instant)

/** The file as the app shows it. */
public fun ReviewFileDiffResponse.toReviewFileDiff(): ReviewFileDiff {
    val file = data
    return ReviewFileDiff(
        index = file.index,
        path = file.path,
        language = file.language.toLanguage(),
        fileCount = file.fileCount,
        additions = file.additions,
        deletions = file.deletions,
        truncated = file.truncated,
        flagged = file.flagged,
        lines = file.lines.map { line ->
            ReviewDiffLine(
                kind = line.kind.value,
                old = line.old,
                new = line.new,
                spans = line.spans.map { span -> ReviewDiffSpan(span.text, span.propertyClass.value) }
            )
        },
        notes = file.notes.map { note -> note.toNote() },
        filesVersion = file.filesVersion
    )
}

private fun FileBody.Language.toLanguage(): DiffLanguage = when (this) {
    FileBody.Language.elixir -> DiffLanguage.ELIXIR
    FileBody.Language.heex -> DiffLanguage.HEEX
    FileBody.Language.erlang -> DiffLanguage.ERLANG
    FileBody.Language.plain -> DiffLanguage.PLAIN
    FileBody.Language.unknown_default_open_api -> DiffLanguage.OTHER
}

private fun NoteBody.toNote(): ReviewFileNote = ReviewFileNote(line, anchored, severity, category, description)
