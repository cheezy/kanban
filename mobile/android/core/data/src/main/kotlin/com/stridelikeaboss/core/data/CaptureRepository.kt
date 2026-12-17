package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.apiCall
import com.stridelikeaboss.core.network.generated.models.MeBoardListResponse
import com.stridelikeaboss.core.network.generated.models.MeCaptureRequest
import java.time.Clock
import kotlinx.coroutines.flow.Flow

/**
 * New task over `GET /api/me/boards` and `POST /api/me/tasks`. The board a
 * save went to is kept in the cache, under the epoch read before the save, so
 * an answer that lands after a sign-out's wipe remembers nothing.
 */
public class CaptureRepository internal constructor(
    private val api: StrideApi,
    private val cache: Cache,
    private val network: Flow<Boolean>,
    private val clock: Clock
) : CaptureSource {
    override suspend fun boards(): CaptureLoad {
        val epoch = cache.epoch()
        val answer = apiCall<MeBoardListResponse?>({ api.listMyBoards() }) { null }
        if (answer != null) {
            keep { cache.store(answer, CacheKey.boards, epoch, clock.instant()) }
            return CaptureLoad.Loaded(answer.toBoards().changeable())
        }
        val kept = cachedOrNull { cache.cached(CacheKey.boards) } ?: return CaptureLoad.Failed
        return CaptureLoad.Kept(kept.value.toBoards().changeable())
    }

    override suspend fun save(boardId: Int, kind: CaptureKind, title: String, description: String): CaptureResult {
        val epoch = cache.epoch()
        val request = MeCaptureRequest(
            boardId = boardId,
            type = kind.type,
            title = title,
            description = description.takeUnless(String::isBlank)
        )
        val result = apiCall(
            {
                api.captureMyTask(request)
                CaptureResult.Saved
            },
            { refused -> captureRefusal(refused.status, refused.body) }
        ) { CaptureResult.Failed }
        if (result == CaptureResult.Saved) keep { cache.store(boardId, CacheKey.captureBoard, epoch, clock.instant()) }
        return result
    }

    override suspend fun lastBoard(): Int? = cachedOrNull { cache.cached(CacheKey.captureBoard) }?.value

    override fun online(): Flow<Boolean> = network

    private fun List<Board>.changeable(): List<Board> = filterNot(Board::readOnly)

    /** A store the cache refuses, after a wipe or while it cannot open, changes nothing the screen shows. */
    private suspend fun keep(write: suspend () -> Unit) {
        try {
            write()
        } catch (_: CacheException) {
            // Only the device's copy is missing.
        }
    }

    private suspend fun <T> cachedOrNull(read: suspend () -> T?): T? = try {
        read()
    } catch (_: CacheException) {
        null
    }

    public companion object {
        /** The app's repository over its one API client, cache and network state. */
        public fun create(
            api: StrideApi,
            cache: Cache,
            connectivity: Connectivity,
            clock: Clock = Clock.systemUTC()
        ): CaptureRepository = CaptureRepository(api = api, cache = cache, network = connectivity.online, clock = clock)
    }
}
