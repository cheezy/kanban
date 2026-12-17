package com.stridelikeaboss.core.data

import kotlinx.coroutines.flow.Flow

/** New task's boards, its save and the board it last saved to; tests pass a fake. */
public interface CaptureSource {
    /** The boards the person can change, from the server, else the device's copy. */
    public suspend fun boards(): CaptureLoad

    /** Saves a task to board [boardId]'s Backlog, sending [title] as typed and [description] when it is not blank. */
    public suspend fun save(boardId: Int, kind: CaptureKind, title: String, description: String): CaptureResult

    /** The board the last save went to, or null; a sign-out forgets it. */
    public suspend fun lastBoard(): Int?

    /** Whether the device has a network now, then its changes. */
    public fun online(): Flow<Boolean>
}
