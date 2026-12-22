package com.stridelikeaboss.core.data

/** A page a push or a link can name, by the id the server knows it by. */
public enum class PageKind { REVIEW, TASK, GOAL, TARGET, BOARD }

/** What the server says of a page before the app opens it. */
public enum class PageCheck {
    /** The person may open it. */
    OPEN,

    /** A task that is archived. */
    ARCHIVED,

    /** The server has no such page for the person: decided, deleted or not theirs. */
    GONE,

    /** The server does not let the person use the app here, as when the plan leaves it out. */
    FORBIDDEN,

    /** No answer to go by, as offline, so the screen opens and shows what it has. */
    UNANSWERED
}

/** Asks the server whether a tap's page still applies. */
public fun interface PageCheckSource {
    public suspend fun check(kind: PageKind, id: Int): PageCheck
}
