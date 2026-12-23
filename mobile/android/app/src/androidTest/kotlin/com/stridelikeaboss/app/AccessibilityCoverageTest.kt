package com.stridelikeaboss.app

import com.stridelikeaboss.feature.boards.TaskTarget
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Holds the audit to the shell's own types: a new destination, route or sheet
 * does not compile here until it names its screen. A device has no sources to
 * read, so `android_accessibility_coverage_test.exs` holds it to the
 * composables.
 */
internal class AccessibilityCoverageTest {
    @Test
    fun everyScreenHasAnAccessibilityCheck() {
        val opened = AuditWalk.entries.flatMap { walk -> walk.screens(hasRail = false) + walk.screens(hasRail = true) }

        assertEquals(emptySet<AuditedScreen>(), AuditedScreen.entries.toSet() - opened.toSet())
    }

    @Test
    fun everyShellScreenHasAnAccessibilityCheck() {
        val opened = AuditWalk.entries.flatMap { walk -> walk.screens(hasRail = false) }.toSet()
        val routes = Destination.entries.map { destination -> ShellRoute.Home(destination) } +
            listOf(
                ShellRoute.Review(1),
                ShellRoute.ReviewFile(1, 0),
                ShellRoute.Task(TaskTarget(1)),
                ShellRoute.Goal(1),
                ShellRoute.Target(1)
            )

        assertEquals(emptyList<ShellRoute>(), routes.filter { route -> route.screen() !in opened })
        assertEquals(emptyList<ShellSheet>(), ShellSheet.entries.filter { sheet -> sheet.screen() !in opened })
    }

    private fun ShellRoute.screen(): AuditedScreen = when (this) {
        is ShellRoute.Home -> destination.screen()
        is ShellRoute.Review -> AuditedScreen.REVIEW
        is ShellRoute.ReviewFile -> AuditedScreen.DIFF
        is ShellRoute.Task -> AuditedScreen.TASK
        is ShellRoute.Goal -> AuditedScreen.GOAL
        is ShellRoute.Target -> AuditedScreen.TARGET
    }

    private fun Destination.screen(): AuditedScreen = when (this) {
        Destination.NOW -> AuditedScreen.NOW
        Destination.REVIEW -> AuditedScreen.REVIEW_QUEUE
        Destination.BOARDS -> AuditedScreen.BOARDS
        Destination.AGENTS -> AuditedScreen.AGENTS
    }

    private fun ShellSheet.screen(): AuditedScreen = when (this) {
        ShellSheet.NEW_TASK -> AuditedScreen.NEW_TASK
    }
}
