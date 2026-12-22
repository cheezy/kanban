package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.apiCall

/**
 * Checks a page with the same request its screen makes. A 404 forgets the
 * cached copy, so a screen opened later offline never shows what is gone, and
 * nothing is stored: the screen asks again and keeps its own answer.
 */
public class PageCheckRepository internal constructor(private val api: StrideApi, private val cache: Cache) :
    PageCheckSource {
    override suspend fun check(kind: PageKind, id: Int): PageCheck = when (kind) {
        PageKind.REVIEW -> page({ cache.forgetReview(id) }) {
            api.getMyReview(id)
            PageCheck.OPEN
        }

        PageKind.TASK -> page({ cache.forgetTask(id) }) {
            if (api.getMyTask(id).`data`.archivedAt == null) PageCheck.OPEN else PageCheck.ARCHIVED
        }

        PageKind.GOAL -> page({ cache.forgetGoal(id) }) {
            api.getMyGoal(id)
            PageCheck.OPEN
        }

        PageKind.TARGET -> page({ cache.forgetTarget(id) }) {
            api.getMyTarget(id)
            PageCheck.OPEN
        }

        PageKind.BOARD -> board(id)
    }

    private suspend fun page(forget: suspend () -> Unit, ask: suspend () -> PageCheck): PageCheck {
        val answer = apiCall({ ask() }, { refused -> refusal(refused.status) }) { PageCheck.UNANSWERED }
        if (answer == PageCheck.GONE) quietly(forget)
        return answer
    }

    /** No request answers for one board, so a board is gone when the boards list leaves it out. */
    private suspend fun board(id: Int): PageCheck = apiCall({
        val listed = api.listMyBoards().`data`.any { board -> board.id == id }
        if (listed) PageCheck.OPEN else PageCheck.GONE
    }) { PageCheck.UNANSWERED }

    /** A cache that cannot open now owes the removal, and reads the copy as missing until then. */
    private suspend fun quietly(forget: suspend () -> Unit) {
        try {
            forget()
        } catch (_: CacheException) {
            // The 404 counts all the same.
        }
    }

    public companion object {
        private const val FORBIDDEN = 403
        private const val NOT_FOUND = 404

        /** The app's checks over its one API client and cache. */
        public fun create(api: StrideApi, cache: Cache): PageCheckRepository = PageCheckRepository(api, cache)

        private fun refusal(status: Int): PageCheck = when (status) {
            NOT_FOUND -> PageCheck.GONE
            FORBIDDEN -> PageCheck.FORBIDDEN
            else -> PageCheck.UNANSWERED
        }
    }
}
