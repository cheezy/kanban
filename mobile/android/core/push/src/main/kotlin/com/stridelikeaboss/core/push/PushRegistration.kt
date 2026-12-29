package com.stridelikeaboss.core.push

/**
 * This device's place among the ones the server sends pushes to. Its token
 * goes to `PUT /api/me/devices/current` alone, and is never kept, logged or
 * shown. A call never fails but for a cancellation: what could not be sent is
 * sent on the next start.
 */
public interface PushRegistration {
    /** Sends the device's push token when notifications are on and the server does not have it yet. */
    public suspend fun register()

    /** [register] without waiting for it, for a caller that must not be held up. */
    public fun registerInBackground()

    /** Takes a [token] Firebase just gave, on the same terms as [register], without waiting for the send. */
    public fun onNewToken(token: String)

    /**
     * Clears the token on the server, for a sign-out the person asks for: call
     * it before the device is revoked, and [forget] after, which deletes Firebase's token.
     */
    public suspend fun unregister()

    /**
     * Drops and deletes the token here once the session has ended. It never waits for a send or the
     * network: a deletion that fails is finished later, with the app closed too.
     */
    public suspend fun forget()

    /**
     * Deletes a token [forget] could not, and waits: whether none is left to delete. It asks
     * [signedOut] where no [register] can come between the answer and the deletion, and leaves a new
     * session's token alone; what [signedOut] throws ends the call with nothing deleted.
     */
    public suspend fun finishForgetting(signedOut: suspend () -> Boolean): Boolean
}
