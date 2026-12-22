package com.stridelikeaboss.feature.settings.notify

import kotlinx.coroutines.flow.StateFlow

/** Whether Turn on notifications still has to be shown on this device. */
public enum class NotifyGate {
    /** The device's answer is not read yet. */
    READING,

    /** Nobody has answered here, so the prompt shows before the shell. */
    ASK,

    /** The prompt was answered or put aside, or its answer cannot be read, which must not ask twice. */
    ANSWERED
}

/** What the app's root knows of the prompt and tells it. */
public interface NotifySession {
    public val gate: StateFlow<NotifyGate>

    /** The shell shows, or is back in front: a push token the server does not have is sent. */
    public fun start()

    /** A tap from outside leads past the prompt: it closes unanswered, and the next launch asks again. */
    public fun putAside()

    /** A sign-out: the choices and any answer still on its way go; the prompt's own answer stays. */
    public fun forget()
}
