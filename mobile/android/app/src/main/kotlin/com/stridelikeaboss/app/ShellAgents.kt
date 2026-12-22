package com.stridelikeaboss.app

import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable

/**
 * What the shell draws for the Agents destination: its first screen, the
 * Live marker the top bar shows beside its title there, a goal or a target
 * opened from it, by its id, and the top bar's button over a target.
 */
@Immutable
internal data class ShellAgents(
    val home: @Composable () -> Unit = {},
    val marker: @Composable () -> Unit = {},
    val goal: @Composable (goalId: Int) -> Unit = {},
    val target: @Composable (targetId: Int) -> Unit = {},
    val targetAction: @Composable () -> Unit = {}
)
