package com.stridelikeaboss.core.data

import java.time.Duration

/** What a Now card does to its task or goal without leaving the screen. */
public interface TaskActions {
    /** Moves task [taskId] to its board's Backlog. */
    public suspend fun moveToBacklog(taskId: Int): TaskActionOutcome

    /** Posts [content] as the person's comment on task [taskId]. */
    public suspend fun reply(taskId: Int, content: String): TaskActionOutcome

    /** The last after_goal attempt of goal [goalId]: its exit code and duration, never its output (decision 9). */
    public suspend fun lastAttempt(goalId: Int): HookAttempt
}

/** How a move or a reply ended. */
public enum class TaskActionOutcome {
    DONE,

    /** The task is no longer where the card put it: gone, changed or no longer movable. */
    TASK_MOVED,

    /** The person may no longer change the task. */
    NOT_ALLOWED,

    /** Backlog cannot take the task, being at its limit or missing from the board, so a retry would fail too. */
    BACKLOG_UNAVAILABLE,

    /** Nothing changed that the app can tell: offline, a server error or an answer it cannot read. */
    FAILED
}

/** A goal's last after_goal attempt, as the phone may show it. */
public sealed interface HookAttempt {
    /** The exit code and how long the hook ran, each null when the agent did not report it. */
    public data class Reported(val exitCode: Int?, val duration: Duration?) : HookAttempt

    /** The attempt could not be loaded. */
    public data object Unavailable : HookAttempt
}
