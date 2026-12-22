package com.stridelikeaboss.feature.agents

import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.OfflineBanner
import com.stridelikeaboss.core.designsystem.component.OfflineNotice
import java.util.TimeZone
import kotlinx.coroutines.launch

/** Opens what the Goal screen leads to, which the app's shell shows. */
public interface GoalNavigator {
    /** Opens the task [taskId] of the board [boardId], read-only. */
    public fun openTask(taskId: Int, boardId: Int)

    /** Opens the review of [taskId], which the person may decide. */
    public fun openReview(taskId: Int)

    /** Leaves the goal for the Goals side of the Agents tab. */
    public fun showGoals()
}

/** The Goal screen of [goalId] over [viewModel], which leads on through [navigator]. */
@Composable
public fun GoalRoute(viewModel: GoalViewModel, goalId: Int, navigator: GoalNavigator, modifier: Modifier = Modifier) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val activity = LocalContext.current.activity()
    val leads by rememberUpdatedState(navigator)
    LaunchedEffect(viewModel, goalId) { viewModel.open(goalId) }
    DisposableEffect(viewModel, activity, goalId) {
        onDispose { viewModel.leave(goalId, activity?.isChangingConfigurations == true) }
    }
    LaunchedEffect(viewModel, lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            launch { viewModel.countMinutes() }
            viewModel.effects.collect { effect ->
                when (effect) {
                    is GoalEffect.OpenTask -> leads.openTask(effect.taskId, effect.boardId)
                    is GoalEffect.OpenReview -> leads.openReview(effect.taskId)
                    GoalEffect.ShowGoals -> leads.showGoals()
                }
            }
        }
    }
    GoalScreen(
        state = state.shownFor(goalId),
        actions = GoalActions(
            onOpenRow = viewModel::openRow,
            onShowGoals = viewModel::showGoals,
            onRefresh = viewModel::refresh
        ),
        modifier = modifier
    )
}

/** What the Goal screen sends back: a task's row opened, Show Goals, a pull to refresh. */
@Immutable
internal data class GoalActions(
    val onOpenRow: (GoalRowContent) -> Unit = {},
    val onShowGoals: () -> Unit = {},
    val onRefresh: () -> Unit = {}
)

/** The AndroidGoal board: the header over the columns, or that the goal is gone. */
@Composable
internal fun GoalScreen(
    state: GoalUiState,
    actions: GoalActions,
    modifier: Modifier = Modifier,
    timeZone: TimeZone = TimeZone.getDefault()
) {
    DetailList(state.refreshing, actions.onRefresh, GoalTags.LIST, modifier) {
        when (state.content) {
            GoalScreenContent.LOADING -> item(key = "loading") {
                DetailSkeleton(stringResource(DesignR.string.goal_loading), SKELETON_HEIGHTS)
            }

            GoalScreenContent.NOTHING_SAVED -> item(key = "nothing") {
                OfflineNotice(
                    stringResource(DesignR.string.now_offline_nothing),
                    Modifier.testTag(GoalTags.NOTHING_SAVED)
                )
            }

            GoalScreenContent.GONE -> item(key = "gone") {
                DetailGone(R.drawable.ic_goal_gone, stringResource(DesignR.string.goal_gone), actions.onShowGoals)
            }

            GoalScreenContent.GOAL -> {
                state.offlineSince?.let { fetchedAt ->
                    item(key = "offline") { OfflineBanner(fetchedAt = fetchedAt, timeZone = timeZone) }
                }
                state.goal?.let { goal -> goalSections(goal, actions.onOpenRow) }
            }
        }
    }
}

private fun LazyListScope.goalSections(goal: GoalDetailContent, onOpenRow: (GoalRowContent) -> Unit) {
    item(key = "header") { GoalHeader(goal) }
    items(goal.groups, key = { group -> group.column.name }) { group -> GoalGroup(group, onOpenRow) }
}

/** The tags the tests find the Goal screen's parts by. */
internal object GoalTags {
    const val LIST = "goal-list"
    const val NOTHING_SAVED = "goal-nothing-saved"
    const val TASK = "goal-task"
}

private val SKELETON_HEIGHTS = listOf(112.dp, 72.dp, 72.dp, 72.dp)
