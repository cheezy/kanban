package com.stridelikeaboss.app

import androidx.activity.compose.BackHandler
import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.exclude
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.wrapContentSize
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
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
import androidx.compose.material3.adaptive.navigationsuite.NavigationSuiteScaffoldLayout
import androidx.compose.material3.adaptive.navigationsuite.NavigationSuiteType
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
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
import androidx.compose.ui.text.style.TextAlign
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
import com.stridelikeaboss.core.designsystem.component.wrapping
import com.stridelikeaboss.feature.boards.TaskTarget

/**
 * The app once signed in, as the AndroidMain, AndroidSettings,
 * AndroidTabletReview and AndroidCapture artboards draw it: the top app bar,
 * the selected destination's screen and the navigation bar or rail, with
 * [settings] pushed over it and the New task sheet, [newTask], over both.
 * With [showsRail] the rail takes the bar's place, the Agents destination is
 * columns, and Review is its [reviewWorkspace] rather than its [review] queue.
 */
@Composable
internal fun AppShell(
    state: ShellState,
    actions: ShellActions,
    modifier: Modifier = Modifier,
    now: @Composable () -> Unit = {},
    review: @Composable () -> Unit = {},
    reviewWorkspace: @Composable (picked: Int?) -> Unit = {},
    boards: @Composable () -> Unit = {},
    reviewDetail: @Composable (taskId: Int) -> Unit = {},
    reviewFile: @Composable (taskId: Int, index: Int) -> Unit = { _, _ -> },
    task: @Composable (TaskTarget) -> Unit = {},
    newTask: @Composable () -> Unit = {},
    agents: ShellAgents = ShellAgents(),
    settings: @Composable () -> Unit = {},
    showsRail: Boolean = windowShowsRail()
) {
    // NavDisplay keeps an entry's content from the frame it first showed, so
    // the entry reads the state through this rather than the value it captured.
    val latest by rememberUpdatedState(state)
    val latestNow by rememberUpdatedState(now)
    val latestReview by rememberUpdatedState(review)
    val latestWorkspace by rememberUpdatedState(reviewWorkspace)
    val latestBoards by rememberUpdatedState(boards)
    val latestDetail by rememberUpdatedState(reviewDetail)
    val latestFile by rememberUpdatedState(reviewFile)
    val latestTask by rememberUpdatedState(task)
    val latestAgents by rememberUpdatedState(agents)
    val latestSettings by rememberUpdatedState(settings)
    val latestRail by rememberUpdatedState(showsRail)
    val screens = if (state.settingsOpen) listOf(ShellScreen.MAIN, ShellScreen.SETTINGS) else listOf(ShellScreen.MAIN)
    NavDisplay(backStack = screens, modifier = modifier, onBack = { actions.back() }) { screen ->
        NavEntry(screen) {
            when (screen) {
                ShellScreen.MAIN -> ShellMain(
                    latest,
                    actions,
                    latestNow,
                    latestReview,
                    latestWorkspace,
                    latestBoards,
                    latestDetail,
                    latestFile,
                    latestTask,
                    latestAgents,
                    latestRail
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
 * The bar and the rail as the boards draw them: the bar inside the screen's
 * scaffold, under its New task button, and the rail, with its own New task
 * button, beside it. The rail pads the system's start inset, so the screen
 * beside it consumes that inset rather than pad it again, as Material's
 * NavigationSuiteScaffold does.
 */
@Composable
private fun ShellMain(
    state: ShellState,
    actions: ShellActions,
    now: @Composable () -> Unit,
    review: @Composable () -> Unit,
    reviewWorkspace: @Composable (picked: Int?) -> Unit,
    boards: @Composable () -> Unit,
    reviewDetail: @Composable (taskId: Int) -> Unit,
    reviewFile: @Composable (taskId: Int, index: Int) -> Unit,
    task: @Composable (TaskTarget) -> Unit,
    agents: ShellAgents,
    showsRail: Boolean
) {
    val latestNow by rememberUpdatedState(now)
    val latestReview by rememberUpdatedState(review)
    val latestBoards by rememberUpdatedState(boards)
    val latestDetail by rememberUpdatedState(reviewDetail)
    val latestFile by rememberUpdatedState(reviewFile)
    val latestTask by rememberUpdatedState(task)
    val latestAgents by rememberUpdatedState(agents)
    val screen: @Composable (ShellRoute) -> Unit = { route ->
        when (route) {
            NOW_HOME -> latestNow()
            REVIEW_HOME -> latestReview()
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
    val readings = Destination.entries.associateWith { badgeReading(state.badge(it)) }
    val panes = if (showsRail) state.statusPanes else null
    val showsWorkspace = showsRail && state.showsReviewWorkspace
    val padsItsOwnEnd = panes != null || showsWorkspace
    NavigationSuiteScaffoldLayout(
        navigationSuite = { if (showsRail) ShellNavigationRail(state, actions, readings) },
        navigationSuiteType = if (showsRail) NavigationSuiteType.NavigationRail else NavigationSuiteType.None
    ) {
        Scaffold(
            modifier = if (showsRail) {
                Modifier.consumeWindowInsets(NavigationRailDefaults.windowInsets.only(WindowInsetsSides.Start))
            } else {
                Modifier
            },
            topBar = {
                if (!state.titlesItself(showsRail)) {
                    ShellTopBar(state, actions, latestAgents, showsAvatar = state.showsNowActions && !showsRail)
                }
            },
            bottomBar = { if (!showsRail && state.showsNavigationBar) ShellNavigationBar(state, actions, readings) },
            floatingActionButton = {
                if (!showsRail && state.showsNowActions) NewTaskButton(onClick = actions::openNewTask)
            },
            // A column beside the rail pads its own list's end, which scrolls under the system's bar.
            contentWindowInsets = contentInsets(state.showsNavigationBar && !padsItsOwnEnd)
        ) { padding ->
            val inset = Modifier.padding(padding).consumeWindowInsets(padding)
            key(state.selected) {
                val kept = rememberSaveableStateHolder()
                if (panes != null) {
                    kept.SaveableStateProvider(PANES) {
                        StatusPanesScreen(panes, actions, latestAgents, screen, inset)
                    }
                } else if (showsWorkspace) {
                    kept.SaveableStateProvider(WORKSPACE) {
                        BackHandler(enabled = state.backClosesReview) { actions.closeReview() }
                        Box(inset) { reviewWorkspace(state.pickedReview) }
                    }
                } else {
                    kept.SaveableStateProvider(STACK) {
                        NavDisplay(backStack = state.stack, modifier = inset, onBack = { actions.back() }) { route ->
                            NavEntry(route) { Box(Modifier.fillMaxSize()) { screen(route) } }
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
                label = { DestinationLabel(destination.label, selected) },
                modifier = readingModifier(readings.getValue(destination)),
                colors = itemColors
            )
        }
    }
}

/** The destination's name in labelMedium, the board's 12 sp, semibold when selected. */
@Composable
internal fun DestinationLabel(@StringRes label: Int, selected: Boolean) {
    val style = LocalTextStyle.current.wrapping()
    Text(
        text = stringResource(label),
        autoSize = WholeWords(style.fontSize),
        fontWeight = if (selected) FontWeight.SemiBold else null,
        textAlign = TextAlign.Center,
        // At 200% a German label is wider than its item: it breaks with a hyphen, not mid-word.
        style = style
    )
}

internal fun readingModifier(reading: String?): Modifier =
    if (reading == null) Modifier else Modifier.semantics { stateDescription = reading }

/**
 * The design's `.m3-dest` label: ink when selected, where Material's default
 * is secondary, and ink-3 otherwise, which Material has no role for.
 */
@Composable
internal fun destinationColors(): NavigationBarItemColors = NavigationBarItemDefaults.colors(
    selectedTextColor = MaterialTheme.colorScheme.onSurface,
    unselectedTextColor = StrideTheme.colors.ink3
)

/** The badge's count in words, for TalkBack, which reads the destination's name as its text. */
@Composable
private fun badgeReading(count: Int?): String? =
    count?.let { pluralStringResource(DesignR.plurals.goal_waiting_on_you, it, it) }

/** The icon with its badge 14 dp right of and 6 dp above the icon's corner, outside the icon's size. */
@Composable
internal fun DestinationIcon(destination: Destination, count: Int?) {
    Box {
        Icon(painterResource(destination.icon), contentDescription = null)
        if (count != null) {
            Box(Modifier.size(0.dp).offset(x = BADGE_X, y = BADGE_Y)) {
                CountBadge(count, Modifier.wrapContentSize(Alignment.TopStart, unbounded = true))
            }
        }
    }
}

/** A screen's or a pane's top bar over [state], which names it. Beside the rail the avatar is the rail's Settings row. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ShellTopBar(
    state: ShellState,
    actions: ShellActions,
    agents: ShellAgents,
    goesBack: Boolean = !state.atRoot,
    showsAvatar: Boolean = state.showsNowActions
) {
    TopAppBar(
        title = {
            val file = state.fileTitle
            val title = state.goalIdentifier ?: stringResource(state.title)
            if (file != null) FileTitle(file) else StrideBarTitle(title, afterBack = goesBack)
        },
        navigationIcon = {
            if (goesBack) StrideBackButton(stringResource(state.backLabel), onClick = { actions.back() })
        },
        actions = {
            if (showsAvatar) {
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
                fontWeight = FontWeight.SemiBold,
                style = MaterialTheme.typography.labelLarge.wrapping()
            )
        }
    }
}

private const val PANES = "panes"
private const val WORKSPACE = "workspace"
private const val STACK = "stack"
private val NOW_HOME = ShellRoute.Home(Destination.NOW)
private val REVIEW_HOME = ShellRoute.Home(Destination.REVIEW)
private val BOARDS_HOME = ShellRoute.Home(Destination.BOARDS)
private val AGENTS_HOME = ShellRoute.Home(Destination.AGENTS)
private val BADGE_X = 14.dp
private val BADGE_Y = (-6).dp
