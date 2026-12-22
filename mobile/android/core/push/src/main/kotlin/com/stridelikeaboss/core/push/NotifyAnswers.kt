package com.stridelikeaboss.core.push

/** How the person answered the Turn on notifications prompt. */
public enum class NotifyAnswer { TURNED_ON, NOT_NOW }

/**
 * The prompt's answer, which belongs to the device: a sign-out keeps it, so
 * the prompt shows once. Each call fails with [PushStoreException] when the
 * store cannot be read or written just now.
 */
public interface NotifyAnswers {
    /** The answer given, or null while there is none. */
    public suspend fun answer(): NotifyAnswer?

    /** Keeps [answer] for good. */
    public suspend fun record(answer: NotifyAnswer)
}
