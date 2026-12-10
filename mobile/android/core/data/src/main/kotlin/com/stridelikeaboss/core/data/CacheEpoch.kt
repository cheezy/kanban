package com.stridelikeaboss.core.data

/**
 * When a request set out, as the cache counts it: read it with
 * [Cache.epoch] before the request and hand it to [Cache.store] with the
 * answer, which is refused when a wipe or a decision came in between.
 */
public class CacheEpoch internal constructor(internal val wipes: Long, internal val moment: Long)
