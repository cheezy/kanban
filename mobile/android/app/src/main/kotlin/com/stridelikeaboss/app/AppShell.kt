package com.stridelikeaboss.app

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.indication
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.exclude
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.layout.wrapContentSize
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.FloatingActionButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemColors
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.NavigationRailDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.ScaffoldDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.adaptive.currentWindowAdaptiveInfo
import androidx.compose.material3.adaptive.navigationsuite.NavigationSuiteScaffoldDefaults
import androidx.compose.material3.adaptive.navigationsuite.NavigationSuiteScaffoldLayout
import androidx.compose.material3.adaptive.navigationsuite.NavigationSuiteType
import androidx.compose.material3.ripple
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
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
import com.stridelikeaboss.core.designsystem.component.StrideBackButton
import com.stridelikeaboss.core.designsystem.component.StrideBarTitle
import com.stridelikeaboss.core.designsystem.component.strideBarColors
import com.stridelikeaboss.feature.boards.TaskTarget

/**
 * The app once signed in, as the AndroidMain, AndroidSettings,
 * AndroidTabletReview and AndroidCapture artboards draw it: the top app bar,
 * the selected destination's screen and the navigation bar or rail, with
 * [settings] pushed over it and the New task sheet, [newTask], over both.
 * Only Review's queue, [review], is told whether the rail shows.
 */
@Composable
internal fun AppShell(
    state: ShellState,
    actions: ShellActions,
    modifier: Modifier = Modifier,
    now: @Composable () -> Unit = {},
    review: @Composable (wide: Boolean) -> Unit = {},
    boards: @Composable () -> Unit = {},
    reviewDetail: @Composable (taskId: Int) -> Unit = {},
    reviewFile: @Composable (taskId: Int, index: Int) -> Unit = { _, _ -> },
    task: @Composable (TaskTarget) -> Unit = {},
    newTask: @Composable () -> Unit = {},
    agents: ShellAgents = ShellAgents(),
    settings: @Composable () -> Unit = {}
) {
    // NavDisplay keeps an entry's content from the frame it first showed, so
    // the entry reads the state through this rather than the value it captured.
    val latest by rememberUpdatedState(state)
    val latestNow by rememberUpdatedState(now)
    val latestReview by rememberUpdatedState(review)
    val latestBoards by rememberUpdatedState(boards)
    val latestDetail by rememberUpdatedState(reviewDetail)
    val latestFile by rememberUpdatedState(reviewFile)
    val latestTask by rememberUpdatedState(task)
    val latestAgents by rememberUpdatedState(agents)
    val latestSettings by rememberUpdatedState(settings)
    val screens = if (state.settingsOpen) listOf(ShellScreen.MAIN, ShellScreen.SETTINGS) else listOf(ShellScreen.MAIN)
    NavDisplay(backStack = screens, modifier = modifier, onBack = { actions.back() }) { screen ->
        NavEntry(screen) {
            when (screen) {
                ShellScreen.MAIN -> ShellMain(
                    latest,
                    actions,
                    latestNow,
                    latestReview,
                    latestBoards,
                    latestDetail,
                    latestFile,
                    latestTask,
                    latestAgents
                )

                ShellScreen.SETTINGS -> latestSettings()
            }
        }
    }
    if (state.sheet == ShellSheet.NEW_TASK) newTask()
}

private enum class ShellScreen {
    MAIN,
    SETTINGS
}

/**
 * Material's scaffold layout picks the bar or the rail by the window's size,
 * and both are drawn here, as the boards draw them: the bar inside the
 * screen's scaffold, under its New task button, and the rail, with its own
 * New task button, beside it. The rail pads the system's start inset, so the
 * screen beside it consumes that inset rather than pad it again, as
 * Material's NavigationSuiteScaffold does.
 */
@Composable
private fun ShellMain(
    state: ShellState,
    actions: ShellActions,
    now: @Composable () -> Unit,
    review: @Composable (wide: Boolean) -> Unit,
    boards: @Composable () -> Unit,
    reviewDetail: @Composable (taskId: Int) -> Unit,
    reviewFile: @Composable (taskId: Int, index: Int) -> Unit,
    task: @Composable (TaskTarget) -> Unit,
    agents: ShellAgents
) {
    val latestNow by rememberUpdatedState(now)
    val latestReview by rememberUpdatedState(review)
    val latestBoards by rememberUpdatedState(boards)
    val latestDetail by rememberUpdatedState(reviewDetail)
    val latestFile by rememberUpdatedState(reviewFile)
    val latestTask by rememberUpdatedState(task)
    val latestAgents by rememberUpdatedState(agents)
    val readings = Destination.entries.associateWith { badgeReading(state.badge(it)) }
    val suiteType = NavigationSuiteScaffoldDefaults.calculateFromAdaptiveInfo(currentWindowAdaptiveInfo())
    val onBar = suiteType == NavigationSuiteType.NavigationBar
    NavigationSuiteScaffoldLayout(
        navigationSuite = { if (!onBar) ShellNavigationRail(state, actions, readings) },
        navigationSuiteType = if (onBar) NavigationSuiteType.None else suiteType
    ) {
        Scaffold(
            modifier = if (onBar) {
                Modifier
            } else {
                Modifier.consumeWindowInsets(NavigationRailDefaults.windowInsets.only(WindowInsetsSides.Start))
            },
            // Beside the rail, Review's queue column draws its own title.
            topBar = { if (onBar || !state.titleInPane) ShellTopBar(state, actions, latestAgents) },
            bottomBar = { if (onBar && state.showsNavigationBar) ShellNavigationBar(state, actions, readings) },
            floatingActionButton = {
                if (onBar && state.showsNowActions) NewTaskButton(onClick = actions::openNewTask)
            },
            contentWindowInsets = contentInsets(state.showsNavigationBar)
        ) { padding ->
            key(state.selected) {
                NavDisplay(
                    backStack = state.stack,
                    modifier = Modifier.padding(padding).consumeWindowInsets(padding),
                    onBack = { actions.back() }
                ) { route ->
                    NavEntry(route) {
                        Box(Modifier.fillMaxSize()) {
                            when (route) {
                                NOW_HOME -> latestNow()
                                REVIEW_HOME -> latestReview(!onBar)
                                BOARDS_HOME -> latestBoards()
                                AGENTS_HOME -> latestAgents.home()
                                is ShellRoute.Review -> latestDetail(route.taskId)
                                is ShellRoute.ReviewFile -> latestFile(route.taskId, route.index)
                                is ShellRoute.Task -> latestTask(route.target)
                                is ShellRoute.Goal -> latestAgents.goal(route.goalId)
                                is ShellRoute.Target -> latestAgents.target(route.targetId)
                                else -> Unit
                            }
                        }
                    }
                }
            }
        }
    }
    // NavDisplay handles a pushed route; this handles the step to Now.
    BackHandler(enabled = state.backGoesToNow) { actions.back() }
}

/** The system bars the screen is padded for; under a review its own bar pads the bottom one, over its colour. */
@Composable
private fun contentInsets(showsNavigationBar: Boolean): WindowInsets = if (showsNavigationBar) {
    ScaffoldDefaults.contentWindowInsets
} else {
    ScaffoldDefaults.contentWindowInsets.exclude(WindowInsets.navigationBars.only(WindowInsetsSides.Bottom))
}

/**
 * The design's `.m3-navbar`: Material's 80 dp bar above the system's
 * navigation bar inset. The board's 24 px below the destinations is that
 * inset, the height of Android's `.safe-bottom`, so the bar adds no padding
 * of its own.
 */
@Composable
private fun ShellNavigationBar(state: ShellState, actions: ShellActions, readings: Map<Destination, String?>) {
    val itemColors = destinationColors()
    NavigationBar {
        for (destination in Destination.entries) {
            val selected = destination == state.selected
            NavigationBarItem(
                selected = selected,
                onClick = { actions.select(destination) },
                icon = { DestinationIcon(destination, state.badge(destination)) },
                label = { DestinationLabel(destination, selected) },
                modifier = readingModifier(readings.getValue(destination)),
                colors = itemColors
            )
        }
    }
}

/**
 * The design's `.rail`: 88 dp of surface-2, 24 dp above and below inside the
 * system's insets, 12 dp between its parts, and its New task button 20 dp
 * further above the destinations, which TalkBack reads as one group of tabs.
 */
@Composable
private fun ShellNavigationRail(state: ShellState, actions: ShellActions, readings: Map<Destination, String?>) {
    val itemColors = destinationColors()
    Column(
        modifier = Modifier
            .fillMaxHeight()
            .background(MaterialTheme.colorScheme.surfaceContainer)
            .windowInsetsPadding(NavigationRailDefaults.windowInsets)
            .width(RAIL_WIDTH)
            .padding(vertical = RAIL_PADDING)
            .selectableGroup(),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(RAIL_SPACING)
    ) {
        RailNewTaskButton(onClick = actions::openNewTask, modifier = Modifier.padding(bottom = RAIL_BUTTON_BELOW))
        for (destination in Destination.entries) {
            RailDestination(
                destination = destination,
                selected = destination == state.selected,
                count = state.badge(destination),
                colors = itemColors,
                onClick = { actions.select(destination) },
                modifier = readingModifier(readings.getValue(destination))
            )
        }
    }
}

/**
 * The design's `.rail .m3-dest`: 80 dp wide, its 64 by 32 dp indicator 4 dp
 * above its name, in the navigation bar's colours.
 */
@Composable
private fun RailDestination(
    destination: Destination,
    selected: Boolean,
    count: Int?,
    colors: NavigationBarItemColors,
    onClick: () -> Unit,
    modifier: Modifier = Modifier
) {
    val interactions = remember { MutableInteractionSource() }
    Column(
        modifier = modifier
            .width(RAIL_ITEM_WIDTH)
            .selectable(
                selected = selected,
                onClick = onClick,
                role = Role.Tab,
                interactionSource = interactions,
                indication = null
            ),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(RAIL_ITEM_SPACING)
    ) {
        Box(
            modifier = Modifier
                .size(INDICATOR_WIDTH, INDICATOR_HEIGHT)
                .clip(CircleShape)
                .background(if (selected) colors.selectedIndicatorColor else Color.Transparent)
                .indication(interactions, ripple()),
            contentAlignment = Alignment.Center
        ) {
            CompositionLocalProvider(
                LocalContentColor provides if (selected) colors.selectedIconColor else colors.unselectedIconColor
            ) { DestinationIcon(destination, count) }
        }
        CompositionLocalProvider(
            LocalContentColor provides if (selected) colors.selectedTextColor else colors.unselectedTextColor,
            LocalTextStyle provides MaterialTheme.typography.labelMedium
        ) { DestinationLabel(destination, selected) }
    }
}

/** The rail's New task button: the design's 56 dp `.m3-fab`, its icon alone and no shadow. */
@Composable
private fun RailNewTaskButton(onClick: () -> Unit, modifier: Modifier = Modifier) {
    FloatingActionButton(
        onClick = onClick,
        modifier = modifier,
        elevation = FloatingActionButtonDefaults.elevation(0.dp, 0.dp, 0.dp, 0.dp)
    ) {
        Icon(
            painterResource(R.drawable.ic_new_task),
            contentDescription = stringResource(DesignR.string.shell_new_task)
        )
    }
}

/** The destination's name in labelMedium, the board's 12 sp, semibold when selected. */
@Composable
private fun DestinationLabel(destination: Destination, selected: Boolean) {
    Text(
        text = stringResource(destination.label),
        fontWeight = if (selected) FontWeight.SemiBold else null,
        // At 200% a German label is wider than its item: it breaks with a hyphen, not mid-word.
        style = LocalTextStyle.current.copy(hyphens = Hyphens.Auto, lineBreak = LineBreak.Paragraph)
    )
}

private fun readingModifier(reading: String?): Modifier =
    if (reading == null) Modifier else Modifier.semantics { stateDescription = reading }

/**
 * The design's `.m3-dest` label: ink when selected, where Material's default
 * is secondary, and ink-3 otherwise, which Material has no role for.
 */
@Composable
private fun destinationColors(): NavigationBarItemColors = NavigationBarItemDefaults.colors(
    selectedTextColor = MaterialTheme.colorScheme.onSurface,
    unselectedTextColor = StrideTheme.colors.ink3
)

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
private fun ShellTopBar(state: ShellState, actions: ShellActions, agents: ShellAgents) {
    TopAppBar(
        title = {
            val file = state.fileTitle
            val title = state.goalIdentifier ?: stringResource(state.title)
            if (file != null) FileTitle(file) else StrideBarTitle(title, afterBack = !state.atRoot)
        },
        navigationIcon = {
            if (!state.atRoot) StrideBackButton(stringResource(state.backLabel), onClick = { actions.back() })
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
            if (state.showsAgentsActions) agents.marker()
            if (state.onTarget) agents.targetAction()
        },
        colors = strideBarColors(MaterialTheme.colorScheme.background)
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

private val NOW_HOME = ShellRoute.Home(Destination.NOW)
private val REVIEW_HOME = ShellRoute.Home(Destination.REVIEW)
private val BOARDS_HOME = ShellRoute.Home(Destination.BOARDS)
private val AGENTS_HOME = ShellRoute.Home(Destination.AGENTS)
private val RAIL_WIDTH = 88.dp
private val RAIL_PADDING = 24.dp
private val RAIL_SPACING = 12.dp
private val RAIL_BUTTON_BELOW = 20.dp
private val RAIL_ITEM_WIDTH = 80.dp
private val RAIL_ITEM_SPACING = 4.dp
private val INDICATOR_WIDTH = 64.dp
private val INDICATOR_HEIGHT = 32.dp
private val BADGE_X = 14.dp
private val BADGE_Y = (-6).dp
