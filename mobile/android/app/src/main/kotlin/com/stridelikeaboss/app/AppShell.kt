package com.stridelikeaboss.app

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.wrapContentSize
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.NavigationRailItemDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.adaptive.navigationsuite.NavigationSuiteDefaults
import androidx.compose.material3.adaptive.navigationsuite.NavigationSuiteItemColors
import androidx.compose.material3.adaptive.navigationsuite.NavigationSuiteScaffold
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.Hyphens
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.unit.dp
import androidx.navigation3.runtime.NavEntry
import androidx.navigation3.ui.NavDisplay
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.AgentAvatar
import com.stridelikeaboss.core.designsystem.component.AgentAvatarContent
import com.stridelikeaboss.core.designsystem.component.AvatarSize
import com.stridelikeaboss.core.designsystem.component.CountBadge

/**
 * The app once signed in, as the AndroidMain and AndroidSettings artboards
 * draw it: a top app bar, the selected destination's screen and the
 * navigation bar (a rail on a wide window, Material's own choice), with the
 * avatar and the New task button on Now's first screen. Settings is pushed
 * over all of it, and the New task sheet is held here, over every
 * destination. Each destination's screen is a blank placeholder until its
 * task builds it.
 *
 * Two departures from the artboard, where the tokens cannot draw it: a
 * destination's label is Material's labelMedium, 13 sp, since the type scale
 * has no 12 sp style, and the bar's bottom padding is the device's navigation
 * bar inset rather than a fixed 24 dp.
 */
@Composable
internal fun AppShell(state: ShellState, actions: ShellActions, modifier: Modifier = Modifier) {
    // NavDisplay keeps an entry's content from the frame it first showed, so
    // the entry reads the state through this rather than the value it captured.
    val latest by rememberUpdatedState(state)
    val screens = if (state.settingsOpen) listOf(ShellScreen.MAIN, ShellScreen.SETTINGS) else listOf(ShellScreen.MAIN)
    NavDisplay(backStack = screens, modifier = modifier, onBack = { actions.back() }) { screen ->
        NavEntry(screen) {
            when (screen) {
                ShellScreen.MAIN -> ShellMain(latest, actions)
                ShellScreen.SETTINGS -> SettingsPlaceholder(onBack = { actions.back() })
            }
        }
    }
    if (state.sheet == ShellSheet.NEW_TASK) NewTaskSheet(onClose = actions::closeSheet)
}

private enum class ShellScreen {
    MAIN,
    SETTINGS
}

@Composable
private fun ShellMain(state: ShellState, actions: ShellActions) {
    val itemColors = destinationColors()
    val readings = Destination.entries.associateWith { badgeReading(state.badge(it)) }
    NavigationSuiteScaffold(
        navigationSuiteItems = {
            for (destination in Destination.entries) {
                val selected = destination == state.selected
                val count = state.badge(destination)
                val reading = readings.getValue(destination)
                item(
                    selected = selected,
                    onClick = { actions.select(destination) },
                    icon = { DestinationIcon(destination, count) },
                    label = {
                        Text(
                            text = stringResource(destination.label),
                            fontWeight = if (selected) FontWeight.SemiBold else null,
                            // At 200% a German label is wider than its item: it breaks with a hyphen, not mid-word.
                            style = LocalTextStyle.current.copy(hyphens = Hyphens.Auto, lineBreak = LineBreak.Paragraph)
                        )
                    },
                    modifier = if (reading == null) Modifier else Modifier.semantics { stateDescription = reading },
                    colors = itemColors
                )
            }
        }
    ) {
        Scaffold(
            topBar = { ShellTopBar(state, actions) },
            floatingActionButton = {
                if (state.showsNowActions) NewTaskButton(onClick = actions::openNewTask)
            }
        ) { padding ->
            key(state.selected) {
                NavDisplay(
                    backStack = state.stack,
                    modifier = Modifier.padding(padding),
                    onBack = { actions.back() }
                ) { route -> NavEntry(route) { Box(Modifier.fillMaxSize()) } }
            }
        }
    }
    // NavDisplay handles a pushed route; this handles the step to Now.
    BackHandler(enabled = state.backGoesToNow) { actions.back() }
}

/** The design's unselected label is ink-3, which Material has no role for. */
@Composable
private fun destinationColors(): NavigationSuiteItemColors {
    val ink3 = StrideTheme.colors.ink3
    return NavigationSuiteDefaults.itemColors(
        navigationBarItemColors = NavigationBarItemDefaults.colors(unselectedTextColor = ink3),
        navigationRailItemColors = NavigationRailItemDefaults.colors(unselectedTextColor = ink3)
    )
}

/** The badge's count in words, for TalkBack, which reads the destination's name as its text. */
@Composable
private fun badgeReading(count: Int?): String? =
    count?.let { pluralStringResource(DesignR.plurals.goal_waiting_on_you, it, it) }

/** The icon with its badge 14 dp right of and 6 dp above the icon's corner, outside the icon's size. */
@Composable
private fun DestinationIcon(destination: Destination, count: Int?) {
    Box {
        Icon(painterResource(destination.icon), contentDescription = null)
        if (count != null) {
            Box(Modifier.size(0.dp).offset(x = BADGE_X, y = BADGE_Y)) {
                CountBadge(count, Modifier.wrapContentSize(Alignment.TopStart, unbounded = true))
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ShellTopBar(state: ShellState, actions: ShellActions) {
    TopAppBar(
        title = { BarTitle(stringResource(state.selected.label), afterBack = !state.atRoot) },
        navigationIcon = {
            if (!state.atRoot) BackButton(stringResource(DesignR.string.shell_back), onClick = { actions.back() })
        },
        actions = {
            if (state.showsNowActions) {
                val settings = stringResource(DesignR.string.shell_settings)
                IconButton(
                    onClick = actions::openSettings,
                    modifier = Modifier.size(MIN_TARGET).semantics { contentDescription = settings }
                ) {
                    Box(Modifier.clearAndSetSemantics {}) {
                        AgentAvatar(
                            AgentAvatarContent(state.person.orEmpty(), isPerson = true),
                            size = AvatarSize.Medium
                        )
                    }
                }
            }
        },
        colors = barColors(MaterialTheme.colorScheme.background)
    )
}

/**
 * The design's `.m3-fab`, an extended button: 16 dp before the icon, 10
 * between, 20 after the label. Material's ExtendedFloatingActionButton puts
 * 12 between, so this lays out its own row.
 */
@Composable
private fun NewTaskButton(onClick: () -> Unit) {
    FloatingActionButton(onClick = onClick) {
        Row(
            modifier = Modifier.padding(start = 16.dp, end = 20.dp),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Icon(painterResource(R.drawable.ic_new_task), contentDescription = null)
            Text(
                text = stringResource(DesignR.string.shell_new_task),
                style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold)
            )
        }
    }
}

private val BADGE_X = 14.dp
private val BADGE_Y = (-6).dp
