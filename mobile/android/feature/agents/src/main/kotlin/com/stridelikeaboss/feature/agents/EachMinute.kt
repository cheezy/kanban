package com.stridelikeaboss.feature.agents

import java.time.Clock
import kotlinx.coroutines.delay

/** Runs [count] now and on each new minute of [clock], as iOS's minute timeline does, until it is cancelled. */
internal suspend fun eachMinute(clock: Clock, count: () -> Unit) {
    while (true) {
        count()
        delay(MINUTE_MILLIS - clock.millis() % MINUTE_MILLIS)
    }
}

private const val MINUTE_MILLIS = 60_000L
