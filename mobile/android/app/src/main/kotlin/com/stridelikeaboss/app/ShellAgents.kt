package com.stridelikeaboss.app

import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable

/**
 * What the shell draws for the Agents destination: its first screen, the
 * Live marker the top bar shows beside its title there, and a goal opened
 * from it, by the goal's id.
 */
@Immutable
internal data class ShellAgents(
    val home: @Composable () -> Unit = {},
    val marker: @Composable () -> Unit = {},
    val goal: @Composable (goalId: Int) -> Unit = {}
)
