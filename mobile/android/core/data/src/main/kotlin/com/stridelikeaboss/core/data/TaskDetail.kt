package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.generated.models.MeTaskDetailResponse
import java.time.Instant

/**
 * One task, read-only, from `GET /api/me/tasks/:id`, with its last 20
 * comments, oldest first. The texts are the server's, shown as sent and never
 * as Markdown; the screen decides what a blank one reads as.
 */
public data class TaskDetail(
    val id: Int,
    val boardId: Int,
    val identifier: String,
    val title: String,
    val priority: String,
    val column: String,
    val description: String?,
    val acceptanceCriteria: String?,
    val keyFiles: List<TaskKeyFile>,
    val securityConsiderations: List<String>,
    val comments: List<TaskComment>,
    val hasMoreComments: Boolean,
    val archived: Boolean
)

/** A file the task expects to change, at its [position] in the task's order when it has one. */
public data class TaskKeyFile(val path: String, val note: String?, val position: Int?)

/** A comment; [agent] names the agent that wrote it, which the screen shows in place of [author]. */
public data class TaskComment(
    val id: Int,
    val author: String,
    val agent: String?,
    val content: String,
    val postedAt: Instant
)

/** What the cache kept of a task, with when it was fetched. */
public data class CachedTask(val task: TaskDetail, val fetchedAt: Instant)

internal fun MeTaskDetailResponse.toTaskDetail(): TaskDetail = `data`.let { task ->
    TaskDetail(
        id = task.id,
        boardId = task.boardId,
        identifier = task.identifier,
        title = task.title,
        priority = task.priority.value,
        column = task.column.name,
        description = task.description,
        acceptanceCriteria = task.acceptanceCriteria,
        keyFiles = task.keyFiles.map { file -> TaskKeyFile(file.filePath, file.note, file.position) },
        securityConsiderations = task.securityConsiderations,
        comments = task.comments.map { comment ->
            TaskComment(
                id = comment.id,
                author = comment.authorName,
                agent = comment.authorAgentName,
                content = comment.content,
                postedAt = comment.insertedAt.toInstant()
            )
        },
        hasMoreComments = task.hasMoreComments,
        archived = task.archivedAt != null
    )
}
