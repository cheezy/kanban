package com.stridelikeaboss.app

import android.content.res.Resources
import android.view.KeyboardShortcutGroup
import android.view.KeyboardShortcutInfo
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.feature.review.ReviewShortcut

/** The review's shortcuts for the system's list of keyboard shortcuts (Meta+/), which draws the keys itself. */
internal fun reviewShortcutGroup(resources: Resources): KeyboardShortcutGroup = KeyboardShortcutGroup(
    resources.getString(DesignR.string.tab_review),
    ReviewShortcut.entries.map { shortcut ->
        KeyboardShortcutInfo(resources.getString(shortcut.label), shortcut.keyCode, NO_MODIFIERS)
    }
)

private const val NO_MODIFIERS = 0
