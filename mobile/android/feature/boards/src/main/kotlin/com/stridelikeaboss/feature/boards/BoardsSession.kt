package com.stridelikeaboss.feature.boards

/**
 * What the shell tells Boards: [start] when the shell shows, signed in, or
 * comes back to the front, [forget] at a sign-out, and [openBacklog] when a
 * screen elsewhere sends the person to a board's Backlog.
 */
public interface BoardsSession {
    public fun start()

    public fun forget()

    public fun openBacklog(boardId: Int)
}
