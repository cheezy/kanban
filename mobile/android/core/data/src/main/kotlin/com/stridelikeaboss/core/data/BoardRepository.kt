package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.apiCall
import com.stridelikeaboss.core.network.generated.models.MeBoardListResponse
import com.stridelikeaboss.core.network.generated.models.MeColumnPageResponse
import com.stridelikeaboss.core.network.generated.models.MePromoteRequest
import java.time.Clock
import java.time.Instant
import kotlinx.coroutines.flow.Flow

/**
 * The boards from `GET /api/me/boards` and their columns from
 * `GET /api/me/boards/:id/columns/:name`. A column's 404 with the board gone
 * from the list means it is no longer the person's, so the cache forgets it;
 * any other failure is a `Failed`, so nothing of the client's reaches a view model.
 */
public class BoardRepository internal constructor(
    private val api: StrideApi,
    private val cache: Cache,
    private val network: Flow<Boolean>,
    private val clock: Clock
) : BoardSource {
    override suspend fun boards(show: (List<Board>, Instant) -> Boolean): BoardLoad {
        val epoch = cache.epoch()
        val answer = apiCall<MeBoardListResponse?>({ api.listMyBoards() }) { null } ?: return BoardLoad.Failed
        val fetchedAt = clock.instant()
        if (show(answer.toBoards(), fetchedAt)) keep { cache.store(answer, CacheKey.boards, epoch, fetchedAt) }
        return BoardLoad.Loaded
    }

    override suspend fun column(
        boardId: Int,
        column: BoardColumn,
        page: Int,
        show: (ColumnPage, Instant) -> Boolean
    ): ColumnLoad {
        val epoch = cache.epoch()
        val fetch: Fetch = apiCall(
            { Fetch.Answer(api.getMyBoardColumn(boardId, column.apiName, page)) },
            { refused -> if (refused.status == NOT_FOUND) Fetch.Gone else Fetch.Failure }
        ) { Fetch.Failure }
        return when (fetch) {
            Fetch.Failure -> ColumnLoad.Failed

            Fetch.Gone -> gone(boardId)

            is Fetch.Answer -> {
                val fetchedAt = clock.instant()
                val shown = show(fetch.response.toColumnPage(column), fetchedAt)
                if (shown && page == FIRST_PAGE) {
                    keep {
                        cache.store(fetch.response, CacheKey.boardColumn(boardId, column.apiName), epoch, fetchedAt)
                    }
                }
                ColumnLoad.Loaded
            }
        }
    }

    override suspend fun cachedBoards(): CachedBoards? = cachedOrNull {
        cache.cached(CacheKey.boards)?.let { kept -> CachedBoards(kept.value.toBoards(), kept.fetchedAt) }
    }

    override suspend fun cachedColumn(boardId: Int, column: BoardColumn): CachedColumn? = cachedOrNull {
        cache.cached(CacheKey.boardColumn(boardId, column.apiName))?.let { kept ->
            CachedColumn(kept.value.toColumnPage(column), kept.fetchedAt)
        }
    }

    /** Sends needs_review as true or false, so the server never reads a missing switch, and leaves an empty list out. */
    override suspend fun promote(
        boardId: Int,
        taskIds: List<Int>,
        goalIds: List<Int>,
        needsReview: Boolean
    ): PromoteResult = apiCall(
        {
            api.promoteMyBoardTasks(
                boardId,
                MePromoteRequest(
                    taskIds = taskIds.takeIf { it.isNotEmpty() },
                    goalIds = goalIds.takeIf { it.isNotEmpty() },
                    needsReview = needsReview
                )
            ).toPromoteResult()
        },
        { refused -> promoteRefusal(refused.status, refused.body, taskIds.size + goalIds.size) }
    ) { PromoteResult.Failed }

    override fun online(): Flow<Boolean> = network

    /**
     * A column's 404 is a gone board only when the boards list no longer has
     * it: a column renamed on the web answers 404 too, and that board stays.
     */
    private suspend fun gone(boardId: Int): ColumnLoad {
        val listed = apiCall<MeBoardListResponse?>({ api.listMyBoards() }) { null } ?: return ColumnLoad.Failed
        if (listed.`data`.any { board -> board.id == boardId }) return ColumnLoad.Failed
        keep { cache.forgetBoard(boardId) }
        return ColumnLoad.Gone
    }

    /** A store or forget the cache refuses, after a wipe or while it cannot open, leaves the screen as it is. */
    private suspend fun keep(write: suspend () -> Unit) {
        try {
            write()
        } catch (_: CacheException) {
            // The answer shows all the same; only its offline copy is missing.
        }
    }

    private suspend fun <T> cachedOrNull(read: suspend () -> T?): T? = try {
        read()
    } catch (_: CacheException) {
        null
    }

    private sealed interface Fetch {
        data class Answer(val response: MeColumnPageResponse) : Fetch

        data object Gone : Fetch

        data object Failure : Fetch
    }

    public companion object {
        private const val NOT_FOUND = 404
        private const val FIRST_PAGE = 1

        /** The app's repository over its one API client, cache and network state. */
        public fun create(
            api: StrideApi,
            cache: Cache,
            connectivity: Connectivity,
            clock: Clock = Clock.systemUTC()
        ): BoardRepository = BoardRepository(api = api, cache = cache, network = connectivity.online, clock = clock)
    }
}
