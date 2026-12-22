package com.stridelikeaboss.feature.settings

/** What the app's shell tells Settings, which it shows over the whole app. */
public interface SettingsSession {
    /** Settings opened, or came back to the front while open: it reads the settings again. */
    public fun start()

    /** The person left Settings; a change on its way is still saved. */
    public fun close()

    /** Nobody is signed in: everything read for the last person goes. */
    public fun forget()
}
