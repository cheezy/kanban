package com.stridelikeaboss.app

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.ui.Modifier
import androidx.navigation3.runtime.NavEntry
import androidx.navigation3.ui.NavDisplay
import com.stridelikeaboss.feature.agents.StatusListDetailPane

/**
 * The Agents destination beside the rail: [panes] in columns, each under its
 * own top bar, with [screen] drawing a route as it does on the phone. System
 * back takes off the last screen opened, the picked one included.
 */
@Composable
internal fun StatusPanesScreen(
    panes: StatusPanes,
    actions: ShellActions,
    agents: ShellAgents,
    screen: @Composable (ShellRoute) -> Unit,
    modifier: Modifier = Modifier
) {
    // The detail's own NavDisplay handles back while it has a screen to go back to.
    BackHandler(enabled = panes.goBack) { actions.back() }
    StatusListDetailPane(
        list = {
            StatusPane(panes.list, actions, agents, goesBack = false) { screen(panes.list.stack.last()) }
        },
        detail = panes.detail?.let { detail ->
            @Composable {
                StatusPane(detail, actions, agents, goesBack = panes.detailGoesBack) {
                    DetailScreens(panes.detailRoutes, actions, screen)
                }
            }
        },
        extra = panes.task?.let { task ->
            @Composable { StatusPane(task, actions, agents, goesBack = true) { screen(task.stack.last()) } }
        },
        modifier = modifier
    )
}

/** A new pick starts a display of its own, so a screen left on its way out never stands in for the one picked. */
@Composable
private fun DetailScreens(routes: List<ShellRoute>, actions: ShellActions, screen: @Composable (ShellRoute) -> Unit) {
    key(routes.first()) {
        NavDisplay(backStack = routes, onBack = { actions.back() }) { route ->
            NavEntry(route) { Box(Modifier.fillMaxSize()) { screen(route) } }
        }
    }
}

@Composable
private fun StatusPane(
    state: ShellState,
    actions: ShellActions,
    agents: ShellAgents,
    goesBack: Boolean,
    content: @Composable () -> Unit
) {
    Column(Modifier.fillMaxSize()) {
        ShellTopBar(state, actions, agents, goesBack = goesBack)
        Box(Modifier.weight(1f)) { content() }
    }
}
