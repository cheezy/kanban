package com.stridelikeaboss.app

import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import com.stridelikeaboss.core.designsystem.R as DesignR

/**
 * One launch of the app through the screens a person reaches from it, opening
 * and auditing each. A walk never presses Approve, Send or Sign out.
 */
internal enum class AuditWalk(private val screens: Set<AuditedScreen>, val steps: AppAudit.() -> Unit) {
    ENTRY(
        setOf(AuditedScreen.SIGN_IN, AuditedScreen.UPDATE_REQUIRED),
        {
            launch()
            audit(AuditedScreen.SIGN_IN)
            showUpdateRequired()
            audit(AuditedScreen.UPDATE_REQUIRED)
        }
    ),
    LOCKED(
        setOf(AuditedScreen.LOCKED),
        {
            launch(stub = "locked")
            tap(text(DesignR.string.sign_in_action))
            shows(text(DesignR.string.sign_in_locked_title))
            audit(AuditedScreen.LOCKED)
        }
    ),
    NOTIFY(
        setOf(AuditedScreen.NOTIFY_PROMPT),
        {
            launch(notify = "grant")
            tap(text(DesignR.string.sign_in_action))
            shows(text(DesignR.string.notify_turn_on))
            audit(AuditedScreen.NOTIFY_PROMPT)
        }
    ),
    NOW(
        setOf(
            AuditedScreen.NOW,
            AuditedScreen.REPLY,
            AuditedScreen.ATTEMPT,
            AuditedScreen.NEW_TASK,
            AuditedScreen.NEW_TASK_BOARDS
        ),
        {
            openShell()
            audit(AuditedScreen.NOW)
            tap(text(DesignR.string.now_reply))
            shows(hasTestTag("now-reply-field"))
            audit(AuditedScreen.REPLY)
            tap(text(DesignR.string.now_reply_cancel))
            tap(text(DesignR.string.now_view_attempt))
            shows(hasTestTag("now-attempt-box"))
            audit(AuditedScreen.ATTEMPT)
            tap(text(DesignR.string.shell_close))
            tap(text(DesignR.string.shell_new_task) or described(DesignR.string.shell_new_task))
            shows(hasTestTag("capture-board"))
            audit(AuditedScreen.NEW_TASK)
            tap(hasTestTag("capture-board"))
            shows(hasTestTag("capture-menu-row"))
            audit(AuditedScreen.NEW_TASK_BOARDS)
        }
    ),
    REVIEW(
        setOf(
            AuditedScreen.REVIEW_QUEUE,
            AuditedScreen.REVIEW,
            AuditedScreen.REVIEW_WORKSPACE,
            AuditedScreen.DIFF,
            AuditedScreen.REQUEST_CHANGES
        ),
        {
            openShell()
            tap(text(DesignR.string.tab_review))
            shows(hasText(REVIEW_TITLE, substring = true))
            audit(AuditedScreen.REVIEW_QUEUE)
            tap(hasText(REVIEW_TITLE, substring = true))
            shows(hasTestTag("review-request-changes"))
            audit(if (hasRail) AuditedScreen.REVIEW_WORKSPACE else AuditedScreen.REVIEW)
            tap(hasTestTag("review-request-changes"))
            shows(hasTestTag("review-changes-field"))
            audit(AuditedScreen.REQUEST_CHANGES)
            tap(hasTestTag("review-changes-cancel"))
            tap(hasContentDescription(REVIEW_FILE, substring = true))
            shows(hasTestTag("diff-line") or hasTestTag("diff-code"))
            audit(if (hasRail) AuditedScreen.REVIEW_WORKSPACE else AuditedScreen.DIFF)
        }
    ),
    BOARDS(
        setOf(AuditedScreen.BOARDS, AuditedScreen.BOARD_MENU, AuditedScreen.TASK, AuditedScreen.PROMOTE),
        {
            openShell()
            tap(text(DesignR.string.tab_boards))
            shows(hasTestTag("boards-card"))
            audit(AuditedScreen.BOARDS)
            tap(hasTestTag("boards-picker"))
            shows(hasTestTag("boards-menu-row"))
            audit(AuditedScreen.BOARD_MENU)
            tap(hasTestTag("boards-menu-row"))
            tap(hasTestTag("boards-card"))
            shows(hasTestTag("task-title"))
            audit(AuditedScreen.TASK)
            goBack()
            tap(described(DesignR.string.boards_promote_select, "W2701"))
            shows(hasTestTag("boards-promote-bar"))
            audit(AuditedScreen.PROMOTE)
        }
    ),
    AGENTS(
        setOf(
            AuditedScreen.AGENTS,
            AuditedScreen.STATUS_PANES,
            AuditedScreen.TARGETS,
            AuditedScreen.GOALS,
            AuditedScreen.TARGET,
            AuditedScreen.GOAL
        ),
        {
            openShell()
            tap(text(DesignR.string.tab_agents))
            shows(hasTestTag("agents-row"))
            audit(AuditedScreen.AGENTS)
            tap(text(DesignR.string.agents_side_goals))
            shows(hasTestTag("agents-goal-row"))
            audit(AuditedScreen.GOALS)
            tap(text(DesignR.string.agents_side_targets))
            shows(hasText(TARGET_TITLE))
            audit(AuditedScreen.TARGETS)
            tap(hasText(TARGET_TITLE))
            shows(hasTestTag("target-goal"))
            audit(AuditedScreen.TARGET)
            if (hasRail) audit(AuditedScreen.STATUS_PANES)
            tap(hasTestTag("target-goal"))
            shows(hasTestTag("goal-task"))
            audit(AuditedScreen.GOAL)
        }
    ),
    SETTINGS(
        setOf(AuditedScreen.SETTINGS, AuditedScreen.ZONES, AuditedScreen.QUIET_HOURS, AuditedScreen.SIGN_OUT),
        {
            openShell()
            tap(text(DesignR.string.shell_settings) or described(DesignR.string.shell_settings))
            shows(hasTestTag("settings-zone"))
            audit(AuditedScreen.SETTINGS)
            tap(hasTestTag("settings-zone"))
            shows(hasTestTag("settings-zone-choice"))
            audit(AuditedScreen.ZONES)
            tap(text(DesignR.string.shell_close))
            tap(hasTestTag("settings-starts"))
            shows(hasTestTag("settings-time-save"))
            audit(AuditedScreen.QUIET_HOURS)
            tap(text(DesignR.string.settings_cancel))
            tap(hasTestTag("settings-sign-out"))
            shows(text(DesignR.string.settings_sign_out_title))
            audit(AuditedScreen.SIGN_OUT)
        }
    );

    /** The walk's screens that show in a window with the rail, or in one without it. */
    fun screens(hasRail: Boolean): Set<AuditedScreen> {
        val other = if (hasRail) AuditWindow.PHONE else AuditWindow.TABLET
        return screens.filterTo(mutableSetOf()) { screen -> screen.window != other }
    }

    companion object {
        /** The fixtures' first review, its first file and the at-risk target. */
        private const val REVIEW_TITLE = "Add a sign-in screen"
        private const val REVIEW_FILE = "SignInView.swift"
        private const val TARGET_TITLE = "1.0 launch"
    }
}
