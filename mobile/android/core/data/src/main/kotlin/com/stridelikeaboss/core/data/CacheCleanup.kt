package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.SessionCleanup

/** Wipes the cache when the server refuses the sign-in, as a revoked device's refresh is. */
public class CacheCleanup(private val cache: Cache) : SessionCleanup {
    override suspend fun clearForSignOut() {
        cache.wipe()
    }
}
