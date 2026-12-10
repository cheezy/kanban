package com.stridelikeaboss.core.data

/** Why the cache did not store or read an entry. None holds a response. */
public sealed class CacheException(message: String, cause: Throwable? = null) : Exception(message, cause) {
    /** The database could not be opened, read or written just now; it is kept for a later try. */
    public class Unavailable internal constructor(cause: Throwable) :
        CacheException("The cache is unavailable", cause)

    /**
     * The answer set out before a wipe, or before its review was decided, so
     * it is not stored: it may belong to someone else or to a decided review.
     */
    public class Superseded internal constructor() : CacheException("The answer is older than the cache")

    /** A child entry, such as a review's file, can be stored only while its parent is cached. */
    public class ParentNotCached internal constructor() : CacheException("The entry's parent is not cached")
}
