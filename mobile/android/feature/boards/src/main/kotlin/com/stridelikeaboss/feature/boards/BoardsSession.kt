package com.stridelikeaboss.feature.boards

/**
 * What the shell tells Boards: [start] when the shell shows, signed in, or
 * comes back to the front, [forget] at a sign-out, [openBacklog] when a screen
 * elsewhere sends the person to a board's Backlog, and [openBoard] when a link
 * names a board.
 */
public interface BoardsSession {
    public fun start()

    public fun forget()

    public fun openBacklog(boardId: Int)

    public fun openBoard(boardId: Int)
}
