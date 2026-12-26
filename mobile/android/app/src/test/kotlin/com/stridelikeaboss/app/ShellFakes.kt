package com.stridelikeaboss.app

import com.stridelikeaboss.core.network.live.LiveLifecycle
import com.stridelikeaboss.feature.agents.AgentsSession
import com.stridelikeaboss.feature.boards.BoardsSession
import com.stridelikeaboss.feature.capture.CaptureSession
import com.stridelikeaboss.feature.now.NowSession
import com.stridelikeaboss.feature.review.ReviewSession
import com.stridelikeaboss.feature.settings.SettingsSession
import com.stridelikeaboss.feature.settings.notify.NotifyGate
import com.stridelikeaboss.feature.settings.notify.NotifySession
import kotlinx.coroutines.flow.MutableStateFlow

/** The notifications prompt, answered unless a test says otherwise, keeping each call the shell makes. */
internal class RecordingNotify : NotifySession {
    override val gate = MutableStateFlow(NotifyGate.ANSWERED)
    val calls = mutableListOf<String>()

    override fun start() {
        calls += "start"
    }

    override fun forget() {
        calls += "forget"
    }

    override fun putAside() {
        calls += "putAside"
        gate.value = NotifyGate.ANSWERED
    }
}

/** A screen's session, keeping each call the shell makes, in order. */
internal class RecordingSession :
    NowSession,
    ReviewSession,
    BoardsSession,
    CaptureSession,
    AgentsSession,
    SettingsSession {
    val calls = mutableListOf<String>()

    override fun start() {
        calls += "start"
    }

    override fun close() {
        calls += "close"
    }

    override fun focus(cardId: String?) {
        calls += "focus $cardId"
    }

    override fun forget() {
        calls += "forget"
    }

    /** The review the queue names after any task. */
    var next: Int? = null

    override fun nextAfter(taskId: Int): Int? {
        calls += "nextAfter $taskId"
        return next
    }

    override fun openBacklog(boardId: Int) {
        calls += "openBacklog $boardId"
    }

    override fun openBoard(boardId: Int) {
        calls += "openBoard $boardId"
    }

    override fun selectAgents() {
        calls += "selectAgents"
    }

    override fun selectGoals() {
        calls += "selectGoals"
    }

    override fun selectTargets() {
        calls += "selectTargets"
    }
}

/** The live channel, keeping each call the shell makes, in order. */
internal class RecordingLive : LiveLifecycle {
    val calls = mutableListOf<String>()

    override fun resume() {
        calls += "resume"
    }

    override fun stop() {
        calls += "stop"
    }

    override fun forget() {
        calls += "forget"
    }
}
