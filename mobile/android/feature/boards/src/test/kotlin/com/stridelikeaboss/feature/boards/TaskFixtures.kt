package com.stridelikeaboss.feature.boards

import com.stridelikeaboss.core.data.CachedTask
import com.stridelikeaboss.core.data.TaskComment
import com.stridelikeaboss.core.data.TaskDetail
import com.stridelikeaboss.core.data.TaskKeyFile
import com.stridelikeaboss.core.data.TaskLoad
import com.stridelikeaboss.core.data.TaskSource
import java.time.Instant
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow

/** The tasks the task screen's tests show, as the Task board draws them. */
internal object Tasks {
    const val TASK_ID = 2701
    const val BOARD_ID = 12
    val NOW: Instant = Instant.parse("2026-11-21T10:05:00Z")

    val memberTable = TaskDetail(
        id = TASK_ID,
        boardId = BOARD_ID,
        identifier = "W2701",
        title = "Add the member table",
        priority = "high",
        column = "Ready",
        description = "List the organization's members with their roles.",
        acceptanceCriteria = "The table lists every member\n\n  Each row shows the role  \n",
        keyFiles = listOf(
            TaskKeyFile("lib/kanban_web/live/org_live/members.ex", "New table", 1),
            TaskKeyFile("lib/kanban/orgs.ex", "  ", 0)
        ),
        securityConsiderations = listOf("Only organization admins see email addresses", "   "),
        comments = listOf(
            TaskComment(
                2,
                "Jeff",
                "Claude",
                "Kept the old column; it goes in a later migration.",
                Instant.parse("2026-11-21T10:00:00Z")
            ),
            TaskComment(
                1,
                "Sam Rivera",
                null,
                "Released because the migration needs a decision: keep the old column?",
                Instant.parse("2026-11-20T09:14:00Z")
            )
        ),
        hasMoreComments = true,
        archived = false
    )

    /** A task captured from the phone: a title and nothing else yet. */
    val captured = TaskDetail(
        id = 2719,
        boardId = BOARD_ID,
        identifier = "W2719",
        title = "Ask legal about the export retention period",
        priority = "medium",
        column = "Backlog",
        description = null,
        acceptanceCriteria = "  \n",
        keyFiles = emptyList(),
        securityConsiderations = emptyList(),
        comments = emptyList(),
        hasMoreComments = false,
        archived = false
    )

    /** The description a task with a long one keeps, its paragraphs and lines as written. */
    const val LONG_DESCRIPTION =
        "Members cannot see who else is in their organization, so admins answer the same question " +
            "by email every week. List every member with their role, newest first, and keep the table " +
            "readable on a phone.\n\n" +
            "Steps:\n" +
            "1. Load the members with their roles in one query.\n" +
            "2. Show admins the email addresses; everyone else sees names only.\n\n" +
            "Leave invitations out: they get their own table in a later task."

    /** A task whose description runs to several paragraphs. */
    val longDescription = memberTable.copy(description = "\n  $LONG_DESCRIPTION  \n")

    /** [count] comments, one a minute, numbered from 1 in the order they were written. */
    fun comments(count: Int): List<TaskComment> = (1..count).map { number ->
        TaskComment(number, "Sam Rivera", null, "Comment $number", NOW.plusSeconds(number * 60L))
    }

    fun state(
        task: TaskDetail = memberTable,
        target: TaskTarget = TaskTarget(task.id, task.boardId),
        online: Boolean = true,
        lastLoadFailed: Boolean = false
    ): TaskDetailUiState = TaskDetailUiState(
        target = target,
        task = TaskContent(task),
        fetchedAt = NOW,
        online = online,
        lastLoadFailed = lastLoadFailed,
        scrollToComments = target.opensAtComments
    )
}

/** A [TaskSource] whose loads wait until a test answers them, with a network the test switches. */
internal class FakeTaskSource(online: Boolean = true) : TaskSource {
    val network = MutableStateFlow(online)
    var saved: CachedTask? = null
    val loads = mutableListOf<Load>()

    override suspend fun load(taskId: Int, show: (TaskDetail, Instant) -> Boolean): TaskLoad {
        val load = Load(taskId, show)
        loads += load
        return load.result.await()
    }

    override suspend fun cached(taskId: Int): CachedTask? = saved?.takeIf { copy -> copy.task.id == taskId }

    override fun online(): Flow<Boolean> = network

    /** One load waiting for its answer. */
    class Load(val taskId: Int, val show: (TaskDetail, Instant) -> Boolean) {
        val result = CompletableDeferred<TaskLoad>()
        var shown: Boolean? = null

        /** The server answered with [task]. */
        fun answer(task: TaskDetail, at: Instant = Tasks.NOW) {
            shown = show(task, at)
            result.complete(TaskLoad.Loaded)
        }

        fun gone() {
            result.complete(TaskLoad.Gone)
        }

        fun fail() {
            result.complete(TaskLoad.Failed)
        }
    }
}
