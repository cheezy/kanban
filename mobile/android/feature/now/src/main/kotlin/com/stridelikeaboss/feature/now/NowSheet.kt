package com.stridelikeaboss.feature.now

import androidx.annotation.DrawableRes
import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.StatusTone
import java.time.Duration
import java.util.Locale

/** The sheet a card's button opens over Now; it lives in the view model, so it outlasts a rotation. */
@Immutable
internal sealed interface NowSheet {
    /** The Reply sheet for [taskId], with what the person has typed so far. */
    data class Reply(
        override val taskId: Int,
        val identifier: String,
        val title: String,
        val draft: String = "",
        val sending: Boolean = false,
        /** Why the last send did not go through, shown in the sheet until the draft changes. */
        val problem: NowNotice? = null
    ) : NowSheet {
        /** What is sent: the draft without the blank space around it. */
        val content: String get() = draft.trim()

        /** A reply counts its characters as code points, so an emoji is one and a Japanese reply is not cut short. */
        val tooLong: Boolean get() = content.codePointCount(0, content.length) > MAX_REPLY

        /** Only online, with something that shows and is not too long, and not while a send is on its way. */
        fun canSend(isOffline: Boolean): Boolean = !isOffline && !sending && VisibleText.shows(content) && !tooLong

        /** The line under the field: why Send waits, or why the last send failed. */
        fun note(isOffline: Boolean): NowText? = when {
            isOffline -> NowText(DesignR.string.now_needs_connection)
            tooLong -> NowText(DesignR.string.now_reply_too_long)
            else -> problem?.text
        }
    }

    /** The goal's last `after_goal` attempt, which never shows the hook's output (decision 9). */
    data class Attempt(val goalId: Int, val identifier: String, val attempt: AttemptState) : NowSheet {
        override val taskId: Int get() = goalId
    }

    /** The task the sheet is about, so a move of another card's task leaves it open. */
    val taskId: Int

    /** A send on its way keeps the Reply sheet open, so the reply is not lost under it. */
    val canDismiss: Boolean get() = (this as? Reply)?.sending != true

    companion object {
        const val MAX_REPLY: Int = 10_000
    }
}

/** What the attempt sheet shows while its request is out and once it is back. */
@Immutable
internal sealed interface AttemptState {
    data object Loading : AttemptState

    data object Unavailable : AttemptState

    /** The exit code and how long the hook ran; either can be missing when the server has none. */
    data class Shown(val exitCode: Int?, val duration: Duration?) : AttemptState {
        /** The exit code as the server sent it, never grouped by the locale. */
        val exitText: NowText
            get() = exitCode?.let { code -> NowText.verbatim(code.toString()) } ?: NOT_REPORTED

        fun durationText(locale: Locale): NowText =
            duration?.let { ran -> NowText.verbatim(HookDuration.text(ran, locale)) } ?: NOT_REPORTED

        private companion object {
            val NOT_REPORTED = NowText(DesignR.string.now_attempt_not_reported)
        }
    }

    /** The sentence the sheet shows in place of its rows, or null once the rows show. */
    val message: NowText?
        get() = when (this) {
            Loading -> NowText(DesignR.string.now_attempt_loading)
            Unavailable -> NowText(DesignR.string.now_attempt_unavailable)
            is Shown -> null
        }
}

/** The notice above the cards after an action, until the person closes it or another replaces it. */
internal enum class NowNotice(val resource: Int, val tone: StatusTone, @param:DrawableRes val icon: Int) {
    MOVED_TO_BACKLOG(DesignR.string.now_moved_to_backlog, StatusTone.Done, R.drawable.ic_now_done),
    REPLY_SENT(DesignR.string.now_reply_sent, StatusTone.Done, R.drawable.ic_now_done),
    TASK_MOVED(DesignR.string.now_task_moved, StatusTone.Blocked, R.drawable.ic_now_problem),
    NOT_ALLOWED(DesignR.string.now_not_allowed, StatusTone.Blocked, R.drawable.ic_now_problem),
    BACKLOG_UNAVAILABLE(DesignR.string.now_backlog_unavailable, StatusTone.Blocked, R.drawable.ic_now_problem),
    FAILED(DesignR.string.now_action_failed, StatusTone.Blocked, R.drawable.ic_now_problem);

    val text: NowText get() = NowText(resource)
}
