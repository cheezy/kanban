package com.stridelikeaboss.app

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.indication
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.sizeIn
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.FloatingActionButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBarItemColors
import androidx.compose.material3.NavigationRailDefaults
import androidx.compose.material3.adaptive.currentWindowAdaptiveInfoV2
import androidx.compose.material3.ripple
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.dp
import androidx.window.core.layout.WindowSizeClass
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.AgentAvatar
import com.stridelikeaboss.core.designsystem.component.AgentAvatarContent
import com.stridelikeaboss.core.designsystem.component.AvatarSize
import com.stridelikeaboss.core.designsystem.component.textScaled

/**
 * Whether the window is wide enough for the rail: medium and wider, whatever
 * its height, posture or device, so a phone on its side has it as a tablet does.
 */
@Composable
internal fun windowShowsRail(): Boolean = currentWindowAdaptiveInfoV2().windowSizeClass
    .isWidthAtLeastBreakpoint(WindowSizeClass.WIDTH_DP_MEDIUM_LOWER_BOUND)

/**
 * The design's `.rail`: 88 dp of surface-2, 24 dp above and below inside the
 * system's insets. Its New task button and destinations stay at the top and
 * Settings at the bottom; a window too short for them scrolls.
 */
@Composable
internal fun ShellNavigationRail(state: ShellState, actions: ShellActions, readings: Map<Destination, String?>) {
    val itemColors = destinationColors()
    Column(
        modifier = Modifier
            .fillMaxHeight()
            .background(MaterialTheme.colorScheme.surfaceContainer)
            .windowInsetsPadding(NavigationRailDefaults.windowInsets)
            .width(RAIL_WIDTH)
            .testTag(RAIL_TAG)
            .verticalScroll(rememberScrollState())
            .padding(vertical = RAIL_PADDING),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.SpaceBetween
    ) {
        RailParts {
            RailNewTaskButton(onClick = actions::openNewTask, modifier = Modifier.padding(bottom = RAIL_BUTTON_BELOW))
            RailParts(Modifier.selectableGroup()) {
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
        RailSettings(state.person, itemColors, onClick = actions::openSettings, Modifier.padding(top = RAIL_SPACING))
    }
}

/** Parts of the rail with the design's 12 dp between them. */
@Composable
private fun RailParts(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    Column(modifier, Arrangement.spacedBy(RAIL_SPACING), Alignment.CenterHorizontally, content)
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
        Box(Modifier.size(INDICATOR_WIDTH, INDICATOR_HEIGHT), contentAlignment = Alignment.Center) {
            // The clip is the indicator's alone: the badge reaches 2 dp above it.
            Box(
                Modifier
                    .matchParentSize()
                    .clip(CircleShape)
                    .background(if (selected) colors.selectedIndicatorColor else Color.Transparent)
                    .indication(interactions, ripple())
            )
            CompositionLocalProvider(
                LocalContentColor provides if (selected) colors.selectedIconColor else colors.unselectedIconColor
            ) { DestinationIcon(destination, count) }
        }
        CompositionLocalProvider(
            LocalContentColor provides if (selected) colors.selectedTextColor else colors.unselectedTextColor,
            LocalTextStyle provides MaterialTheme.typography.labelMedium
        ) { DestinationLabel(destination.label, selected) }
    }
}

/**
 * The rail's last row, a button rather than a tab, since Settings opens over
 * every destination: [person]'s 24 dp avatar where a destination has its icon.
 */
@Composable
private fun RailSettings(
    person: String?,
    colors: NavigationBarItemColors,
    onClick: () -> Unit,
    modifier: Modifier = Modifier
) {
    val interactions = remember { MutableInteractionSource() }
    Column(
        modifier = modifier
            .width(RAIL_ITEM_WIDTH)
            .clickable(interactions, indication = null, role = Role.Button, onClick = onClick),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(RAIL_ITEM_SPACING)
    ) {
        Box(
            modifier = Modifier
                .sizeIn(minWidth = INDICATOR_WIDTH, minHeight = INDICATOR_HEIGHT)
                .clip(CircleShape)
                .indication(interactions, ripple())
                .clearAndSetSemantics {},
            contentAlignment = Alignment.Center
        ) {
            AgentAvatar(
                AgentAvatarContent(person.orEmpty(), isPerson = true),
                Modifier.size(textScaled(RAIL_AVATAR)),
                AvatarSize.Small
            )
        }
        CompositionLocalProvider(
            LocalContentColor provides colors.unselectedTextColor,
            LocalTextStyle provides MaterialTheme.typography.labelMedium
        ) { DestinationLabel(DesignR.string.shell_settings, selected = false) }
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

/** The tag the shell's tests find the rail by. */
internal const val RAIL_TAG = "shell-rail"

private const val RAIL_AVATAR = 24f
private val RAIL_WIDTH = 88.dp
private val RAIL_PADDING = 24.dp
private val RAIL_SPACING = 12.dp
private val RAIL_BUTTON_BELOW = 20.dp
private val RAIL_ITEM_WIDTH = 80.dp
private val RAIL_ITEM_SPACING = 4.dp
private val INDICATOR_WIDTH = 64.dp
private val INDICATOR_HEIGHT = 32.dp
