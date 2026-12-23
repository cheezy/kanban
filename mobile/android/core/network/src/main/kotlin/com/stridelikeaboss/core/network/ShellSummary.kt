package com.stridelikeaboss.core.network

/**
 * What the app shell shows around its screens: the signed-in person's name,
 * for the avatar in the top bar, and how many decisions wait on them, for the
 * Now badge. Either is null when the server could not say.
 */
public data class ShellSummary(val name: String?, val waiting: Int?)

/** Loads the shell's summary. [ApiShellSummary] is the app's; tests pass a fake. */
public fun interface ShellSummarySource {
    public suspend fun load(): ShellSummary

    /** Tells the server the device's time zone, once the summary shows: a slow answer here must not hold it back. */
    public suspend fun tellZone() {}
}

/**
 * Asks through `GET /api/me` and `GET /api/me/decisions`, one after the other.
 * A failure of either leaves its half null, and the shell keeps what it showed:
 * a sign-in that ended meanwhile is announced by the token store, not here.
 */
public class ApiShellSummary(private val api: StrideApi) : ShellSummarySource {
    override suspend fun load(): ShellSummary = ShellSummary(
        name = apiCall({ api.getMe().data.user.displayName }) { null },
        waiting = apiCall({ api.listMyDecisions().data.summary.waiting }) { null }
    )
}
