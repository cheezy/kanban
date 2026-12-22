package com.stridelikeaboss.feature.agents

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.GoalContent
import com.stridelikeaboss.core.designsystem.component.GoalSection
import com.stridelikeaboss.core.designsystem.component.OfflineBanner
import com.stridelikeaboss.core.designsystem.component.OfflineNotice
import com.stridelikeaboss.core.designsystem.component.StrideCard
import com.stridelikeaboss.core.designsystem.component.currentLocale
import com.stridelikeaboss.core.designsystem.component.wrapping
import java.util.TimeZone
import kotlinx.coroutines.launch

/** Opens what an Agents row names, a goal or a target, which the app's shell shows. */
public interface AgentsNavigator {
    public fun openGoal(goalId: Int)

    public fun openTarget(targetId: Int)
}

/**
 * The Agents tab over [viewModel], with its Targets side over [targets] and
 * its Goals side over [goals], opening a goal or a target through [navigator].
 */
@Composable
public fun AgentsRoute(
    viewModel: AgentsViewModel,
    targets: TargetsViewModel,
    goals: GoalsViewModel,
    navigator: AgentsNavigator,
    modifier: Modifier = Modifier
) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    val targetsState by targets.uiState.collectAsStateWithLifecycle()
    val goalsState by goals.uiState.collectAsStateWithLifecycle()
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val opens by rememberUpdatedState(navigator)
    LaunchedEffect(viewModel, targets, goals, lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            launch { viewModel.countMinutes() }
            launch {
                targets.effects.collect { effect ->
                    when (effect) {
                        is TargetsEffect.OpenTarget -> opens.openTarget(effect.targetId)
                    }
                }
            }
            launch {
                goals.effects.collect { effect ->
                    when (effect) {
                        is GoalsEffect.OpenGoal -> opens.openGoal(effect.goalId)
                    }
                }
            }
            viewModel.effects.collect { effect ->
                when (effect) {
                    is AgentsEffect.OpenGoal -> opens.openGoal(effect.goalId)
                }
            }
        }
    }
    AgentsScreen(
        state = state,
        targets = targetsState,
        goals = goalsState,
        actions = AgentsActions(
            onSelect = viewModel::select,
            onOpenGoal = viewModel::openGoal,
            onOpenTarget = targets::openTarget,
            onRefreshTargets = targets::refresh,
            onRefreshGoals = goals::refresh,
            goals = GoalsActions(goals::select, goals::openGoal, goals::showMore)
        ),
        modifier = modifier
    )
}

/** What the Agents screen sends back: a side chosen, a goal or target opened, a pull to refresh a list. */
@Immutable
internal data class AgentsActions(
    val onSelect: (AgentsSide) -> Unit = {},
    val onOpenGoal: (GoalContent) -> Unit = {},
    val onOpenTarget: (TargetRowContent) -> Unit = {},
    val onRefreshTargets: () -> Unit = {},
    val onRefreshGoals: () -> Unit = {},
    val goals: GoalsActions = GoalsActions()
) {
    /** A pull asks again for the chosen side's list; the live channel keeps the roster current. */
    fun refresh(side: AgentsSide) = when (side) {
        AgentsSide.AGENTS -> Unit
        AgentsSide.TARGETS -> onRefreshTargets()
        AgentsSide.GOALS -> onRefreshGoals()
    }
}

/**
 * The AndroidAgents board: the switch, then the side chosen (who is working
 * now and the open goals on Agents, the targets on Targets, all the goals on
 * Goals) in one column at most 640 dp wide.
 */
@Composable
internal fun AgentsScreen(
    state: AgentsUiState,
    targets: TargetsUiState,
    goals: GoalsUiState,
    actions: AgentsActions,
    modifier: Modifier = Modifier,
    timeZone: TimeZone = TimeZone.getDefault()
) {
    val bottomInset = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    PullToRefreshBox(
        isRefreshing = state.isRefreshing(targets.refreshing, goals.refreshing),
        onRefresh = { actions.refresh(state.side) },
        modifier = modifier.fillMaxSize(),
        enabled = state.pullsToRefresh,
        contentAlignment = Alignment.TopCenter
    ) {
        val gaps = SideGaps.of(state.side)
        LazyColumn(
            modifier = Modifier.widthIn(max = MAX_WIDTH).fillMaxWidth().testTag(AgentsTags.LIST),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 16.dp + bottomInset),
            verticalArrangement = Arrangement.spacedBy(gaps.between)
        ) {
            item(key = "switch") {
                AgentsSwitch(
                    state.chips(targets.count, goals.openCount),
                    actions.onSelect,
                    Modifier.padding(bottom = 4.dp + gaps.underTop)
                )
            }
            state.bannerSince(targets.offlineSince, goals.offlineSince)?.let { fetchedAt ->
                item(key = "offline") {
                    OfflineBanner(
                        fetchedAt = fetchedAt,
                        modifier = Modifier.padding(bottom = gaps.underTop),
                        timeZone = timeZone
                    )
                }
            }
            when (state.side) {
                AgentsSide.AGENTS -> agentsSide(state, actions.onOpenGoal)
                AgentsSide.TARGETS -> targetsSide(targets, actions.onOpenTarget)
                AgentsSide.GOALS -> goalsSide(goals, actions.goals)
            }
        }
    }
}

private fun LazyListScope.agentsSide(state: AgentsUiState, onOpenGoal: (GoalContent) -> Unit) {
    when (state.content) {
        AgentsContent.LOADING -> item(key = "loading") { LoadingSkeleton() }

        AgentsContent.NOTHING_SAVED -> item(key = "nothing") {
            OfflineNotice(
                stringResource(DesignR.string.now_offline_nothing),
                Modifier.testTag(AgentsTags.NOTHING_SAVED)
            )
        }

        AgentsContent.EMPTY -> item(key = "empty") { EmptyState() }

        AgentsContent.ROSTER -> {
            if (state.showsWorkingNow) workingNow(state)
            if (state.showsGoals) goals(state, onOpenGoal)
        }
    }
}

private fun LazyListScope.workingNow(state: AgentsUiState) {
    item(key = "working-heading") {
        SectionHeading(
            title = stringResource(DesignR.string.agents_working_now),
            detail = agentsString(state.busySummary),
            modifier = Modifier.padding(horizontal = 2.dp)
        )
    }
    item(key = "agents") {
        StrideCard(
            modifier = Modifier.testTag(AgentsTags.ROWS),
            contentPadding = PaddingValues(CARD_LINE),
            spacing = 0.dp
        ) {
            state.rows.forEachIndexed { index, row -> AgentRow(row, first = index == 0) }
        }
    }
}

private fun LazyListScope.goals(state: AgentsUiState, onOpenGoal: (GoalContent) -> Unit) {
    item(key = "goals-heading") {
        SectionHeading(
            title = stringResource(DesignR.string.agents_side_goals),
            detail = agentsString(state.goalsHeading),
            modifier = Modifier.padding(start = 2.dp, top = 10.dp, end = 2.dp)
        )
    }
    item(key = "goals") {
        GoalSection(
            goals = state.goals.map(AgentGoalCard::content),
            modifier = Modifier.testTag(AgentsTags.GOALS),
            onOpen = onOpenGoal
        )
    }
}

/** The board's `.ucase` heading with its `.meta` count, if any, beside it, the heading read as one by TalkBack. */
@Composable
internal fun SectionHeading(title: String, detail: String?, modifier: Modifier = Modifier) {
    val colors = StrideTheme.colors
    Row(
        modifier = modifier.fillMaxWidth().semantics(mergeDescendants = true) { heading() },
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Text(
            text = title.uppercase(currentLocale()),
            color = colors.ink3,
            style = StrideTextStyles.label.wrapping(),
            modifier = Modifier.weight(1f)
        )
        detail?.let { count ->
            Text(text = count, color = colors.ink3, style = StrideTextStyles.footnote.wrapping())
        }
    }
}

/** Sunken rows in the shape of the agents card, read as one label. */
@Composable
private fun LoadingSkeleton() {
    val label = stringResource(DesignR.string.agents_loading)
    Column(
        modifier = Modifier.clearAndSetSemantics {
            contentDescription = label
            testTag = AgentsTags.LOADING
        },
        verticalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        repeat(SKELETON_ROWS) {
            Box(
                Modifier
                    .fillMaxWidth()
                    .height(SKELETON_HEIGHT)
                    .background(StrideTheme.colors.surfaceSunken, MaterialTheme.shapes.large)
            )
        }
    }
}

/** No agent and no open goal: the board's `.meta` line. */
@Composable
private fun EmptyState() {
    Text(
        text = stringResource(DesignR.string.agents_empty),
        color = StrideTheme.colors.ink3,
        style = StrideTextStyles.footnote.wrapping(),
        modifier = Modifier.fillMaxWidth().padding(horizontal = 2.dp).testTag(AgentsTags.EMPTY)
    )
}

/** The tags the tests find the screen's parts by. */
internal object AgentsTags {
    const val LIST = "agents-list"
    const val SWITCH = "agents-switch"
    const val ROWS = "agents-rows"
    const val ROW = "agents-row"
    const val GOALS = "agents-goals"
    const val LOADING = "agents-loading"
    const val NOTHING_SAVED = "agents-nothing-saved"
    const val EMPTY = "agents-empty"
    const val LIVE = "agents-live"
    const val TARGET = "agents-target"
    const val TARGET_OPENS = "agents-target-opens"
    const val TARGET_ROWS = "agents-target-rows"
    const val TARGET_TILES = "agents-target-tiles"
    const val TARGETS_LOADING = "agents-targets-loading"
    const val TARGETS_NOTHING_SAVED = "agents-targets-nothing-saved"
    const val TARGETS_EMPTY = "agents-targets-empty"
    const val GOALS_FILTERS = "agents-goals-filters"
    const val GOAL_ROW = "agents-goal-row"
    const val GOALS_MORE = "agents-goals-more"
    const val GOALS_NOTHING_SAVED = "agents-goals-nothing-saved"
    const val GOALS_EMPTY = "agents-goals-empty"
}

/**
 * The gaps the boards draw on a side: [between] its items, and [underTop],
 * which the switch and the banner carry themselves where the items touch.
 */
private data class SideGaps(val between: Dp, val underTop: Dp = 0.dp) {
    companion object {
        fun of(side: AgentsSide): SideGaps = when (side) {
            AgentsSide.AGENTS -> SideGaps(between = 8.dp)
            AgentsSide.TARGETS -> SideGaps(between = 10.dp)
            AgentsSide.GOALS -> SideGaps(between = 0.dp, underTop = GOALS_GAP)
        }
    }
}

private val MAX_WIDTH = 640.dp
private val CARD_LINE = 1.dp
private val SKELETON_HEIGHT = 72.dp
private const val SKELETON_ROWS = 3
