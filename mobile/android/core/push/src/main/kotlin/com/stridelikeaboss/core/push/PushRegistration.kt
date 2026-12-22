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

    /** Clears the token on the server, for a sign-out the person asks for: call it before the device is revoked. */
    public suspend fun unregister()

    /** Drops the token here once the session has ended; it never waits for a send or the network. */
    public suspend fun forget()
}
