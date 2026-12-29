package com.stridelikeaboss.app.push

import com.stridelikeaboss.core.data.NotificationChoice
import com.stridelikeaboss.core.data.NotificationPreferences
import com.stridelikeaboss.core.data.NotificationSettingsRepository
import com.stridelikeaboss.core.data.NotificationSettingsSource
import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.push.NotificationAccess
import com.stridelikeaboss.core.push.NotifyAnswer
import com.stridelikeaboss.core.push.NotifyAnswers
import com.stridelikeaboss.core.push.PushRegistration
import com.stridelikeaboss.feature.settings.notify.NotifyServices

/**
 * How a debug build launched with the `stride.stubNotify` extra answers the
 * notifications prompt of a stub sign-in: from the shared fixtures, with
 * Android's answer given in place of its dialog and nothing kept on the device
 * or sent to Firebase.
 */
internal enum class StubNotify(private val answer: String?) {
    /** Android shows the app's notifications. */
    GRANT("grant"),

    /** Android was told not to show them. */
    DENY("deny"),

    /** The server refuses the save. */
    FAIL("fail"),

    /** The prompt was answered before, so the launch opens on the shell. */
    ANSWERED(null);

    fun services(api: StrideApi): NotifyServices {
        val settings = NotificationSettingsRepository.create(api)
        return NotifyServices(
            settings = if (this == FAIL) RefusedSettings(settings) else settings,
            push = NoPushRegistration,
            answers = MemoryNotifyAnswers(NotifyAnswer.TURNED_ON.takeIf { this == ANSWERED }),
            access = StubNotificationAccess(shows = this != DENY),
            deviceZone = { "Europe/London" }
        )
    }

    companion object {
        /** The stub [answer] names; one it does not know shows no prompt, as none does. */
        fun named(answer: String?): StubNotify = entries.firstOrNull { it.answer == answer } ?: ANSWERED
    }
}

private class RefusedSettings(private val settings: NotificationSettingsSource) : NotificationSettingsSource {
    override suspend fun load(): NotificationPreferences? = settings.load()

    override suspend fun save(choice: NotificationChoice): Boolean = false
}

/** Holds the answer until the process ends. */
private class MemoryNotifyAnswers(private var given: NotifyAnswer?) : NotifyAnswers {
    override suspend fun answer(): NotifyAnswer? = given

    override suspend fun record(answer: NotifyAnswer) {
        given = answer
    }
}

private class StubNotificationAccess(private val shows: Boolean) : NotificationAccess {
    override val asksPermission: Boolean = false

    override fun enabled(): Boolean = shows
}

/** A stub sign-in's push registration, which sends nothing to Firebase or the server. */
internal object NoPushRegistration : PushRegistration {
    override suspend fun register() = Unit

    override fun registerInBackground() = Unit

    override fun onNewToken(token: String) = Unit

    override suspend fun unregister() = Unit

    override suspend fun forget() = Unit

    override suspend fun finishForgetting(signedOut: suspend () -> Boolean): Boolean = true
}
