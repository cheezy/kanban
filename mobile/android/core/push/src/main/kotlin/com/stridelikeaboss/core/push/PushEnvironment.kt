package com.stridelikeaboss.core.push

import com.stridelikeaboss.core.network.generated.models.UserDeviceUpdate

/**
 * Which Firebase project a push token belongs to, as the server names it:
 * [SANDBOX] is a debug build's, [PRODUCTION] a release build's, so a test push
 * never reaches the app from Google Play.
 */
public enum class PushEnvironment(internal val wire: UserDeviceUpdate.PushEnvironment) {
    SANDBOX(UserDeviceUpdate.PushEnvironment.sandbox),
    PRODUCTION(UserDeviceUpdate.PushEnvironment.production);

    public companion object {
        /** The environment of this build. */
        public fun of(debug: Boolean): PushEnvironment = if (debug) SANDBOX else PRODUCTION
    }
}
