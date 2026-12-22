package com.stridelikeaboss.feature.settings.notify

import com.stridelikeaboss.core.data.NotificationSettingsSource
import com.stridelikeaboss.core.push.NotificationAccess
import com.stridelikeaboss.core.push.NotifyAnswers
import com.stridelikeaboss.core.push.PushRegistration

/** What the prompt runs on: the app's real parts, or a debug build's stub. */
public class NotifyServices(
    internal val settings: NotificationSettingsSource,
    internal val push: PushRegistration,
    internal val answers: NotifyAnswers,
    internal val access: NotificationAccess,
    /** The device's zone as an IANA name, read at each use, since the person can travel. */
    internal val deviceZone: () -> String
)
