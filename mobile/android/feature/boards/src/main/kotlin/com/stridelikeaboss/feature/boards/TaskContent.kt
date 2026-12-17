package com.stridelikeaboss.feature.boards

import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.data.TaskComment
import com.stridelikeaboss.core.data.TaskDetail
import com.stridelikeaboss.core.designsystem.component.Priority
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale

/**
 * What the read-only task shows, built from the server's answer. The server's
 * text is kept as it came, shown as plain text; blank lines and blank notes
 * are dropped, so an empty section says so instead of showing nothing.
 */
@Immutable
internal data class TaskContent(
    val taskId: Int,
    val boardId: Int,
    val identifier: String,
    val title: String,
    val priority: Priority?,
    /** The column's name, which the board's owner chose. */
    val column: String,
    val description: String?,
    val criteria: List<String>,
    val keyFiles: List<TaskKeyFileRow>,
    val securityNotes: List<String>,
    /** The last [SHOWN_COMMENTS], oldest first. */
    val comments: List<TaskCommentRow>,
    /** The task has comments older than these, which only the web shows. */
    val hasMoreComments: Boolean,
    val archived: Boolean
) {
    constructor(task: TaskDetail) : this(
        taskId = task.id,
        boardId = task.boardId,
        identifier = task.identifier,
        title = task.title,
        priority = Priority.fromApi(task.priority),
        column = task.column,
        description = nonBlank(task.description),
        criteria = lines(task.acceptanceCriteria),
        keyFiles = task.keyFiles
            .withIndex()
            .sortedWith(compareBy({ (offset, file) -> file.position ?: offset }, { (offset, _) -> offset }))
            .map { (_, file) -> TaskKeyFileRow(file.path, nonBlank(file.note)) },
        securityNotes = task.securityConsiderations.mapNotNull(::nonBlank),
        comments = task.comments
            .sortedWith(compareBy({ comment -> comment.postedAt }, { comment -> comment.id }))
            .takeLast(SHOWN_COMMENTS)
            .map(::TaskCommentRow),
        hasMoreComments = task.hasMoreComments,
        archived = task.archived
    )
}

/** A file the task expects to change, with its note when it has one. */
@Immutable
internal data class TaskKeyFileRow(val path: String, val note: String?)

/** A comment, under the agent's name when an agent wrote it. */
@Immutable
internal data class TaskCommentRow(val id: Int, val author: String, val content: String, val postedAt: Instant) {
    constructor(comment: TaskComment) : this(
        id = comment.id,
        author = nonBlank(comment.agent) ?: comment.author,
        content = comment.content,
        postedAt = comment.postedAt
    )

    /** The day it was written, in the locale's abbreviated form and [zone]. */
    fun postedDate(locale: Locale, zone: ZoneId): String =
        DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(locale).withZone(zone).format(postedAt)

    /** The time it was written, in the locale's short form and [zone]. */
    fun postedTime(locale: Locale, zone: ZoneId): String =
        DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).withLocale(locale).withZone(zone).format(postedAt)
}

/** How many comments the screen shows; the web shows the older ones. */
internal const val SHOWN_COMMENTS = 20

/** The text's lines with something on them, trimmed. */
internal fun lines(text: String?): List<String> = text.orEmpty().lines().mapNotNull(::nonBlank)

/** The text trimmed, or null when nothing is left. */
internal fun nonBlank(text: String?): String? = text?.trim()?.takeIf(String::isNotEmpty)
