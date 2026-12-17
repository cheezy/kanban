package com.stridelikeaboss.core.data

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import com.stridelikeaboss.core.network.generated.models.MeBoardListResponse
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** What forgetting a gone board removes from the cache, and the late answers it refuses. */
@RunWith(AndroidJUnit4::class)
class CacheBoardTest {
    @get:Rule
    internal val rule = CacheRule()

    private val api = FixtureStrideApi()

    @Test
    fun `forgetting a board removes its columns`() = runTest {
        val cache = rule.cache()
        cache.store(api.getMyBoardColumn(BOARD, "Backlog"), CacheKey.boardColumn(BOARD, "Backlog"), cache.epoch())
        cache.store(api.getMyBoardColumn(BOARD, "Done"), CacheKey.boardColumn(BOARD, "Done"), cache.epoch())

        cache.forgetBoard(BOARD)

        assertNull(cache.cached(CacheKey.boardColumn(BOARD, "Backlog")))
        assertNull(cache.cached(CacheKey.boardColumn(BOARD, "Done")))
    }

    @Test
    fun `forgetting a board leaves another board's columns`() = runTest {
        val cache = rule.cache()
        cache.store(api.getMyBoardColumn(OTHER, "Backlog"), CacheKey.boardColumn(OTHER, "Backlog"), cache.epoch())

        cache.forgetBoard(BOARD)

        assertNotNull(cache.cached(CacheKey.boardColumn(OTHER, "Backlog")))
    }

    @Test
    fun `forgetting a board drops it from the saved list and keeps the rest`() = runTest {
        val cache = rule.cache()
        cache.store(twoBoards(), CacheKey.boards, cache.epoch())

        cache.forgetBoard(BOARD)

        assertEquals(listOf(OTHER), cache.cached(CacheKey.boards)?.value?.`data`?.map { board -> board.id })
    }

    @Test
    fun `a boards list that set out before the forget is refused`() = runTest {
        val cache = rule.cache()
        val before = cache.epoch()

        cache.forgetBoard(BOARD)

        failure<CacheException.Superseded> { cache.store(api.listMyBoards(), CacheKey.boards, before) }
        assertNull(cache.cached(CacheKey.boards))
    }

    @Test
    fun `a column read that set out before the forget is refused`() = runTest {
        val cache = rule.cache()
        val before = cache.epoch()

        cache.forgetBoard(BOARD)

        failure<CacheException.Superseded> {
            cache.store(api.getMyBoardColumn(BOARD, "Ready"), CacheKey.boardColumn(BOARD, "Ready"), before)
        }
    }

    @Test
    fun `a boards list that set out after the forget is kept`() = runTest {
        val cache = rule.cache()
        cache.forgetBoard(BOARD)

        succeeds { cache.store(api.listMyBoards(), CacheKey.boards, cache.epoch()) }

        assertNotNull(cache.cached(CacheKey.boards))
    }

    private suspend fun twoBoards(): MeBoardListResponse {
        val board = api.listMyBoards().`data`.single()
        return MeBoardListResponse(listOf(board, board.copy(id = OTHER, name = "Sales")))
    }

    private companion object {
        const val BOARD = 12
        const val OTHER = 40
    }
}
