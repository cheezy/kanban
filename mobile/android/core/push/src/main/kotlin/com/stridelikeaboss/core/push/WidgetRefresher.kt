package com.stridelikeaboss.core.push

/**
 * Draws the placed home-screen widgets again from what the app has cached.
 * The widget module's is the app's; it is named here so the messaging
 * service can ask for it without depending on the widget.
 */
public fun interface WidgetRefresher {
    /** Asks for the refresh and returns at once. It never asks the server. */
    public fun refresh()
}
