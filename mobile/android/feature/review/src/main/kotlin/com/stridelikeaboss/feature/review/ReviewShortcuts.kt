package com.stridelikeaboss.feature.review

import android.view.KeyEvent as AndroidKeyEvent
import androidx.annotation.StringRes
import androidx.compose.foundation.focusGroup
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.focusTarget
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isAltPressed
import androidx.compose.ui.input.key.isCtrlPressed
import androidx.compose.ui.input.key.isMetaPressed
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalView
import com.stridelikeaboss.core.designsystem.R as DesignR

/**
 * A key that works a review, on a tablet's keyboard or one attached to a
 * phone. [keyCode] is the key itself, so it works in every input language,
 * [cap] is what the design prints on it and [label] what the system's list
 * of keyboard shortcuts calls it.
 */
public enum class ReviewShortcut(
    public val keyCode: Int,
    internal val cap: String,
    @get:StringRes public val label: Int
) {
    NEXT(AndroidKeyEvent.KEYCODE_J, "J", DesignR.string.review_shortcut_next),
    PREVIOUS(AndroidKeyEvent.KEYCODE_K, "K", DesignR.string.review_shortcut_previous),
    NEXT_FILE(AndroidKeyEvent.KEYCODE_F, "F", DesignR.string.diff_next_file),
    APPROVE(AndroidKeyEvent.KEYCODE_A, "A", DesignR.string.review_approve),
    REQUEST_CHANGES(AndroidKeyEvent.KEYCODE_R, "R", DesignR.string.review_request_changes)
}

/**
 * Which shortcuts work now on the review of [taskId]: a key does only what
 * could be tapped, and nothing while a sheet or a dialog is open ([blocked]).
 */
@Immutable
internal data class ReviewShortcuts(
    val taskId: Int? = null,
    /** The review below this one in the queue, or null at its end. */
    val next: Int? = null,
    /** The review above this one in the queue, or null at its start. */
    val previous: Int? = null,
    val turnsFile: Boolean = false,
    val approves: Boolean = false,
    val requestsChanges: Boolean = false,
    val blocked: Boolean = false
) {
    fun isOn(shortcut: ReviewShortcut): Boolean = !blocked && when (shortcut) {
        ReviewShortcut.NEXT -> next != null
        ReviewShortcut.PREVIOUS -> previous != null
        ReviewShortcut.NEXT_FILE -> turnsFile
        ReviewShortcut.APPROVE -> approves
        ReviewShortcut.REQUEST_CHANGES -> requestsChanges
    }

    /** Does what [shortcut] does through [actions], when it is on, and says whether it did. */
    fun run(shortcut: ReviewShortcut, actions: ReviewShortcutActions): Boolean {
        if (!isOn(shortcut)) return false
        when (shortcut) {
            ReviewShortcut.NEXT -> next?.let(actions.onShow)
            ReviewShortcut.PREVIOUS -> previous?.let(actions.onShow)
            ReviewShortcut.NEXT_FILE -> actions.onNextFile()
            ReviewShortcut.APPROVE -> actions.onDecide(ReviewDecision.APPROVE)
            ReviewShortcut.REQUEST_CHANGES -> actions.onDecide(ReviewDecision.REQUEST_CHANGES)
        }
        return true
    }
}

/** What the shortcuts do: the same calls the screen's row, buttons and pager make. */
internal class ReviewShortcutActions(
    val onShow: (Int) -> Unit = {},
    val onNextFile: () -> Unit = {},
    val onDecide: (ReviewDecision) -> Unit = {}
)

/** J, K, F, A and R on the picked review; J and K wait for an approval, whose answer a move would drop. */
internal fun ReviewWorkspaceUiState.shortcuts(queue: ReviewQueueUiState, blocked: Boolean): ReviewShortcuts =
    review.decisions(picked, queue, blocked).copy(turnsFile = showsFile && diff.canPage)

/**
 * J, K, A and R on the phone's screen of [taskId], which shows no file. All
 * wait while this state is another review's: after J, the screen that slides
 * away would otherwise take the focus back from the one that replaces it.
 */
internal fun ReviewUiState.shortcuts(taskId: Int, queue: ReviewQueueUiState, blocked: Boolean): ReviewShortcuts =
    decisions(taskId, queue, blocked = blocked || this.taskId != taskId)

private fun ReviewUiState.decisions(taskId: Int?, queue: ReviewQueueUiState, blocked: Boolean) = ReviewShortcuts(
    taskId = taskId,
    next = queue.below(taskId).takeUnless { approving },
    previous = queue.above(taskId).takeUnless { approving },
    approves = canApprove,
    requestsChanges = canRequestChanges,
    blocked = blocked
)

/** F on the file screen, on while its Next is. */
internal fun DiffUiState.shortcuts(blocked: Boolean): ReviewShortcuts =
    ReviewShortcuts(taskId = taskId, turnsFile = screen == DiffScreenContent.FILES && canPage, blocked = blocked)

/**
 * Runs the keys [shortcuts] has on before any child sees them, and leaves
 * every other key alone, as well as each one typed into a text field. Keys
 * reach only what holds the focus, so this takes it when nothing inside does:
 * at first, on another review, once a sheet is gone, and when what held it
 * goes or is disabled, but not when the person moves it out of the screen.
 */
@Composable
internal fun Modifier.reviewShortcuts(shortcuts: ReviewShortcuts, actions: ReviewShortcutActions): Modifier {
    val latest by rememberUpdatedState(shortcuts)
    val does by rememberUpdatedState(actions)
    val view = LocalView.current
    val focus = remember { FocusRequester() }
    var holdsFocus by remember { mutableStateOf(false) }
    var movedOut by remember { mutableStateOf(false) }
    LaunchedEffect(focus, shortcuts.taskId, shortcuts.blocked) {
        if (!latest.blocked && !holdsFocus) focus.requestFocus()
    }
    LaunchedEffect(focus, holdsFocus) {
        if (!latest.blocked && !holdsFocus && !movedOut) focus.requestFocus()
    }
    return this
        .onFocusChanged { state ->
            holdsFocus = state.hasFocus
            if (state.hasFocus) movedOut = false
        }
        // Called for a move alone: what goes or is disabled loses the focus without it. The group is around the
        // screen's own target, whose moves would not call it.
        .focusProperties { onExit = { movedOut = true } }
        .focusGroup()
        .onPreviewKeyEvent { event ->
            val shortcut = event.shortcut()
            shortcut != null && !view.onCheckIsTextEditor() && latest.run(shortcut, does)
        }
        .focusRequester(focus)
        .focusTarget()
}

/** The shortcut whose key this presses, alone and not held down: with Ctrl, Alt or Meta it is the system's or the app's. */
private fun KeyEvent.shortcut(): ReviewShortcut? {
    if (type != KeyEventType.KeyDown || nativeKeyEvent.repeatCount > 0) return null
    if (isCtrlPressed || isAltPressed || isMetaPressed) return null
    return ReviewShortcut.entries.firstOrNull { shortcut -> shortcut.keyCode == nativeKeyEvent.keyCode }
}
