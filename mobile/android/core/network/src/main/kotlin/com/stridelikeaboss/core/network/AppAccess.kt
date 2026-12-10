package com.stridelikeaboss.core.network

/** Whether the signed-in person's plan includes the app. */
public enum class AppAccess {
    UNLOCKED,

    /** The person is not in an Organization with the Organization plan. */
    LOCKED,

    /** The server could not say. The app carries on as signed in, and asks again. */
    UNKNOWN
}

/** Asks whether the plan includes the app. [ApiAppAccess] is the app's; tests pass a fake. */
public fun interface AppAccessSource {
    public suspend fun load(): AppAccess
}

/**
 * Asks through `GET /api/me`. Any failure reads as [AppAccess.UNKNOWN]: a
 * sign-in that ended meanwhile is announced by the token store, not here.
 */
public class ApiAppAccess(private val api: StrideApi) : AppAccessSource {
    override suspend fun load(): AppAccess = apiCall({
        if (api.getMe().data.appUnlocked) AppAccess.UNLOCKED else AppAccess.LOCKED
    }) { AppAccess.UNKNOWN }
}
