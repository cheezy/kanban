package com.stridelikeaboss.app

/** Where a screen shows: anywhere, only beside the bottom bar, or only beside the rail. */
internal enum class AuditWindow { ANY, PHONE, TABLET }

/**
 * The screens, sheets, dialogs and menus the accessibility audit opens, by the
 * [composable] that draws each. `android_accessibility_coverage_test.exs`
 * fails when the app draws one that is not here.
 */
internal enum class AuditedScreen(val composable: String, val window: AuditWindow = AuditWindow.ANY) {
    SIGN_IN("SignInScreen"),
    UPDATE_REQUIRED("UpdateRequiredScreen"),
    LOCKED("LockedPanel"),
    NOTIFY_PROMPT("NotifyPromptScreen"),
    NOW("NowScreen"),
    REPLY("ReplySheet"),
    ATTEMPT("AttemptSheet"),
    NEW_TASK("CaptureSheet"),
    NEW_TASK_BOARDS("BoardMenu"),
    REVIEW_QUEUE("ReviewQueueScreen"),
    REVIEW("ReviewScreen", AuditWindow.PHONE),
    REVIEW_WORKSPACE("ReviewWorkspaceScreen", AuditWindow.TABLET),
    DIFF("DiffScreen", AuditWindow.PHONE),
    REQUEST_CHANGES("RequestChangesSheet"),
    BOARDS("BoardsScreen"),
    BOARD_MENU("BoardPicker"),
    TASK("TaskDetailScreen"),
    PROMOTE("PromoteBar"),
    AGENTS("AgentsScreen"),
    STATUS_PANES("StatusPanesScreen", AuditWindow.TABLET),
    TARGETS("AgentsScreen"),
    GOALS("AgentsScreen"),
    TARGET("TargetScreen"),
    GOAL("GoalScreen"),
    SETTINGS("SettingsScreen"),
    ZONES("ZoneSheet"),
    QUIET_HOURS("TimeDialog"),
    SIGN_OUT("SignOutDialog")
}
