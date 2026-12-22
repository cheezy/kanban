package com.stridelikeaboss.app.route

import com.stridelikeaboss.core.data.PageCheck
import com.stridelikeaboss.core.data.PageCheckSource
import com.stridelikeaboss.core.data.PageKind
import com.stridelikeaboss.core.network.StrideApi

/**
 * A debug build's check for a stub sign-in: the shared fixtures answer for any
 * id, so a page is open, but for a board the fixtures' list leaves out.
 */
internal class StubPageCheck(private val api: StrideApi) : PageCheckSource {
    override suspend fun check(kind: PageKind, id: Int): PageCheck {
        val listed = kind != PageKind.BOARD || api.listMyBoards().`data`.any { board -> board.id == id }
        return if (listed) PageCheck.OPEN else PageCheck.GONE
    }
}
