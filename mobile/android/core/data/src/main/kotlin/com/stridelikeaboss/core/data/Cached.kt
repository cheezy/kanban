package com.stridelikeaboss.core.data

import java.time.Instant

/** A cached response and when it was fetched, which the offline banner shows. */
@ConsistentCopyVisibility
public data class Cached<T> internal constructor(val value: T, val fetchedAt: Instant)
