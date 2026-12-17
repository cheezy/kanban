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
import androidx.compose.runtime.Composable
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
import com.stridelikeaboss.core.designsystem.component.StatusTone
import com.stridelikeaboss.core.designsystem.component.StrideCard
import com.stridelikeaboss.core.designsystem.component.StrideNotice
import com.stridelikeaboss.core.designsystem.component.currentLocale
import com.stridelikeaboss.core.designsystem.component.wrapping
import java.util.TimeZone
import kotlinx.coroutines.launch

/** Opens the goal an Agents goal card names, which the app's shell shows. */
public fun interface AgentsNavigator {
    public fun openGoal(goalId: Int)
}

/** The Agents tab over [viewModel], opening a goal through [navigator]. */
@Composable
public fun AgentsRoute(viewModel: AgentsViewModel, navigator: AgentsNavigator, modifier: Modifier = Modifier) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val opens by rememberUpdatedState(navigator)
    LaunchedEffect(viewModel, lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            launch { viewModel.countMinutes() }
            viewModel.effects.collect { effect ->
                when (effect) {
                    is AgentsEffect.OpenGoal -> opens.openGoal(effect.goalId)
                }
            }
        }
    }
    AgentsScreen(state = state, onSelect = viewModel::select, onOpenGoal = viewModel::openGoal, modifier = modifier)
}

/**
 * The AndroidAgents board: the switch, then on the Agents side who is working
 * now and the open goals they work on, in one column at most 640 dp wide;
 * [AgentsUiState.content] decides what stands in for them.
 */
@Composable
internal fun AgentsScreen(
    state: AgentsUiState,
    onSelect: (AgentsSide) -> Unit,
    onOpenGoal: (GoalContent) -> Unit,
    modifier: Modifier = Modifier,
    timeZone: TimeZone = TimeZone.getDefault()
) {
    val bottomInset = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    Column(modifier = modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally) {
        LazyColumn(
            modifier = Modifier.widthIn(max = MAX_WIDTH).fillMaxWidth().testTag(AgentsTags.LIST),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 16.dp + bottomInset),
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            item(key = "switch") { AgentsSwitch(state.chips, onSelect, Modifier.padding(bottom = 4.dp)) }
            state.offlineSince?.let { fetchedAt ->
                item(key = "offline") { OfflineBanner(fetchedAt = fetchedAt, timeZone = timeZone) }
            }
            val later = state.laterText
            if (later == null) {
                agentsSide(state, onOpenGoal)
            } else {
                item(key = "later") {
                    StrideNotice(
                        text = agentsString(later),
                        icon = R.drawable.ic_agents_later,
                        tone = StatusTone.Ready,
                        modifier = Modifier.testTag(AgentsTags.LATER)
                    )
                }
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

/** The board's `.ucase` heading with its `.meta` count beside it, the heading read as one by TalkBack. */
@Composable
private fun SectionHeading(title: String, detail: String, modifier: Modifier = Modifier) {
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
        Text(text = detail, color = colors.ink3, style = StrideTextStyles.footnote.wrapping())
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
    const val LATER = "agents-later"
    const val LOADING = "agents-loading"
    const val NOTHING_SAVED = "agents-nothing-saved"
    const val EMPTY = "agents-empty"
    const val LIVE = "agents-live"
}

private val MAX_WIDTH = 640.dp
private val CARD_LINE = 1.dp
private val SKELETON_HEIGHT = 72.dp
private const val SKELETON_ROWS = 3
