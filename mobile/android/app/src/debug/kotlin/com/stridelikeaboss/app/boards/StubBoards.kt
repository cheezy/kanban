package com.stridelikeaboss.app.boards

import com.stridelikeaboss.core.data.Board
import com.stridelikeaboss.core.data.BoardColumn
import com.stridelikeaboss.core.data.BoardLoad
import com.stridelikeaboss.core.data.BoardSource
import com.stridelikeaboss.core.data.CachedBoards
import com.stridelikeaboss.core.data.CachedColumn
import com.stridelikeaboss.core.data.ColumnLoad
import com.stridelikeaboss.core.data.ColumnPage
import com.stridelikeaboss.core.data.PromoteResult
import com.stridelikeaboss.core.data.toBoards
import com.stridelikeaboss.core.data.toColumnPage
import com.stridelikeaboss.core.data.toPromoteResult
import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.generated.models.MePromoteRequest
import java.time.Clock
import java.time.Instant
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flowOf

/**
 * A debug build's boards for a stub sign-in, from the shared fixtures: every
 * column answers with the fixture's one page, and it keeps nothing and is
 * always online, so a stub launch leaves nothing on the device.
 */
internal class StubBoards(private val api: StrideApi, private val clock: Clock) : BoardSource {
    override suspend fun boards(show: (List<Board>, Instant) -> Boolean): BoardLoad {
        show(api.listMyBoards().toBoards(), clock.instant())
        return BoardLoad.Loaded
    }

    override suspend fun column(
        boardId: Int,
        column: BoardColumn,
        page: Int,
        show: (ColumnPage, Instant) -> Boolean
    ): ColumnLoad {
        show(api.getMyBoardColumn(boardId, column.name.lowercase(), page).toColumnPage(column), clock.instant())
        return ColumnLoad.Loaded
    }

    override suspend fun cachedBoards(): CachedBoards? = null

    override suspend fun cachedColumn(boardId: Int, column: BoardColumn): CachedColumn? = null

    override suspend fun promote(
        boardId: Int,
        taskIds: List<Int>,
        goalIds: List<Int>,
        needsReview: Boolean
    ): PromoteResult = api.promoteMyBoardTasks(
        boardId,
        MePromoteRequest(taskIds = taskIds, goalIds = goalIds, needsReview = needsReview)
    ).toPromoteResult()

    override fun online(): Flow<Boolean> = flowOf(true)
}
