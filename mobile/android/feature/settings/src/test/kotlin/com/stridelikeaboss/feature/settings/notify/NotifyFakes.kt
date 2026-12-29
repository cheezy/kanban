package com.stridelikeaboss.feature.settings.notify

import com.stridelikeaboss.core.data.NotificationChoice
import com.stridelikeaboss.core.data.NotificationPreferences
import com.stridelikeaboss.core.data.NotificationSettingsSource
import com.stridelikeaboss.core.data.NotifyMode
import com.stridelikeaboss.core.push.NotificationAccess
import com.stridelikeaboss.core.push.NotifyAnswer
import com.stridelikeaboss.core.push.NotifyAnswers
import com.stridelikeaboss.core.push.PushRegistration
import com.stridelikeaboss.core.push.PushStoreException
import java.io.IOException
import java.time.LocalTime
import kotlinx.coroutines.CompletableDeferred

/** Settings that differ from the prompt's own defaults in every part, so a test sees which of the two shows. */
internal val HELD = NotificationPreferences(
    mode = NotifyMode.EVERY,
    quietHoursEnabled = false,
    quietStart = LocalTime.of(21, 30),
    quietEnd = LocalTime.of(6, 15),
    timeZone = "America/New_York"
)

/** A server holding [held]; null [held] stands for one that cannot be read. */
internal class FakeNotificationSettings(var held: NotificationPreferences? = HELD) : NotificationSettingsSource {
    var loads = 0
    val saves = mutableListOf<NotificationChoice>()
    var accepts = true

    /** What a call waits for, when a test wants to act while it is on its way. */
    var loadWaits: CompletableDeferred<Unit>? = null
    var saveWaits: CompletableDeferred<Unit>? = null

    override suspend fun load(): NotificationPreferences? {
        loads += 1
        loadWaits?.await()
        return held
    }

    override suspend fun save(choice: NotificationChoice): Boolean {
        saves += choice
        saveWaits?.await()
        return accepts
    }
}

/** Counts what the prompt asks of the registration. */
internal class FakePush : PushRegistration {
    var registers = 0
    var others = 0

    override suspend fun register() {
        others += 1
    }

    override fun registerInBackground() {
        registers += 1
    }

    override fun onNewToken(token: String) {
        others += 1
    }

    override suspend fun unregister() {
        others += 1
    }

    override suspend fun forget() {
        others += 1
    }

    override suspend fun finishForgetting(signedOut: suspend () -> Boolean): Boolean {
        others += 1
        return true
    }
}

/** The device's kept answer, which outlives a view model as the store on disk does. */
internal class FakeAnswers(var kept: NotifyAnswer? = null) : NotifyAnswers {
    var readable = true
    var writable = true

    override suspend fun answer(): NotifyAnswer? {
        if (!readable) throw PushStoreException(IOException("not now"))
        return kept
    }

    override suspend fun record(answer: NotifyAnswer) {
        if (!writable) throw PushStoreException(IOException("not now"))
        kept = answer
    }
}

internal class FakeAccess(override var asksPermission: Boolean = true, var on: Boolean = true) : NotificationAccess {
    override fun enabled(): Boolean = on
}
