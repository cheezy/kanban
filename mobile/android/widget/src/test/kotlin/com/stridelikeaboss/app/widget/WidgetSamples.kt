package com.stridelikeaboss.app.widget

import android.content.Context
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.test.core.app.ApplicationProvider
import com.stridelikeaboss.core.data.WaitingDecision
import com.stridelikeaboss.core.data.WaitingDecisions
import java.time.Duration
import java.time.Instant

/** The Surfaces artboard's five decisions, and the sizes it draws the widget at. */
internal object WidgetSamples {
    val NOW: Instant = Instant.parse("2026-12-22T12:00:00Z")
    val SMALL = DpSize(172.dp, 164.dp)
    val MEDIUM = DpSize(358.dp, 172.dp)

    val REVIEW = WaitingDecision("review", "W2701", taskId = 2701, boardId = 7, holdsUp = 3)
    val EXPIRED = WaitingDecision("claim_expired", "W2702", taskId = 2702, boardId = 7, holdsUp = 2)
    val HOOK = WaitingDecision("hook_failed", "G509", taskId = 509, boardId = 7, holdsUp = 0)
    val RELEASED = WaitingDecision("released", "W2703", taskId = 2703, boardId = 8, holdsUp = 1)
    val READY_EMPTY = WaitingDecision("ready_empty", null, taskId = null, boardId = 9, holdsUp = 0)

    val FIVE = listOf(REVIEW, EXPIRED, HOOK, RELEASED, READY_EMPTY)

    val context: Context get() = ApplicationProvider.getApplicationContext()

    fun list(
        items: List<WaitingDecision> = FIVE,
        waiting: Int = items.size,
        age: Duration = Duration.ZERO
    ): WaitingDecisions = WaitingDecisions(waiting, items, NOW - age)

    fun data(
        items: List<WaitingDecision> = FIVE,
        waiting: Int = items.size,
        age: Duration = Duration.ZERO
    ): DecisionsWidgetData.Waiting = DecisionsWidgetData.of(list(items, waiting, age), NOW)

    /** What [data] says in [layout], before anything is dropped for room. */
    fun face(data: DecisionsWidgetData, layout: DecisionsWidgetLayout): DecisionsWidgetFace =
        DecisionsWidgetWords(context).face(data, layout)
}
