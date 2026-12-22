package com.stridelikeaboss.feature.agents

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.OfflineBanner
import com.stridelikeaboss.core.designsystem.component.OfflineNotice
import java.util.TimeZone

/** Opens what the Target screen leads to, which the app's shell shows. */
public interface TargetNavigator {
    public fun openGoal(goalId: Int)

    /** Opens the target's web page in a Custom Tab. */
    public fun openOnWeb(targetId: Int)

    /** Leaves the target for the Goals side of the Agents tab. */
    public fun showGoals()
}

/** The Target screen of [targetId] over [viewModel], which leads on through [navigator]. */
@Composable
public fun TargetRoute(
    viewModel: TargetViewModel,
    targetId: Int,
    navigator: TargetNavigator,
    modifier: Modifier = Modifier
) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val activity = LocalContext.current.activity()
    val leads by rememberUpdatedState(navigator)
    LaunchedEffect(viewModel, targetId) { viewModel.open(targetId) }
    DisposableEffect(viewModel, activity) {
        onDispose { viewModel.leave(activity?.isChangingConfigurations == true) }
    }
    LaunchedEffect(viewModel, lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            viewModel.effects.collect { effect ->
                when (effect) {
                    is TargetEffect.OpenGoal -> leads.openGoal(effect.goalId)
                    is TargetEffect.OpenOnWeb -> leads.openOnWeb(effect.targetId)
                    TargetEffect.ShowGoals -> leads.showGoals()
                }
            }
        }
    }
    TargetScreen(
        state = state.shownFor(targetId),
        actions = TargetActions(
            onOpenGoal = viewModel::openGoal,
            onShowGoals = viewModel::showGoals,
            onRefresh = viewModel::refresh
        ),
        modifier = modifier
    )
}

/** The top bar's Open on the web, while the target shows. */
@Composable
public fun TargetWebAction(viewModel: TargetViewModel, modifier: Modifier = Modifier) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    if (state.canOpenOnWeb) TargetWebButton(viewModel::openOnWeb, modifier)
}

/** The board's `.icon-btn` with the external-link icon: Material lays its own out at 40 dp, the board at 48. */
@Composable
internal fun TargetWebButton(onOpenOnWeb: () -> Unit, modifier: Modifier = Modifier) {
    IconButton(onClick = onOpenOnWeb, modifier = modifier.size(48.dp)) {
        Icon(
            painterResource(R.drawable.ic_target_external),
            contentDescription = stringResource(DesignR.string.now_open_on_web),
            tint = StrideTheme.colors.ink2,
            modifier = Modifier.size(24.dp)
        )
    }
}

/** What the Target screen sends back: a goal opened, Show Goals, a pull to refresh. */
@Immutable
internal data class TargetActions(
    val onOpenGoal: (TargetGoalContent) -> Unit = {},
    val onShowGoals: () -> Unit = {},
    val onRefresh: () -> Unit = {}
)

/** The AndroidTarget board in one column at most 640 dp wide, or that the target can't be opened. */
@Composable
internal fun TargetScreen(
    state: TargetUiState,
    actions: TargetActions,
    modifier: Modifier = Modifier,
    timeZone: TimeZone = TimeZone.getDefault()
) {
    val bottomInset = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    PullToRefreshBox(
        isRefreshing = state.refreshing,
        onRefresh = actions.onRefresh,
        modifier = modifier.fillMaxSize(),
        contentAlignment = Alignment.TopCenter
    ) {
        LazyColumn(
            modifier = Modifier.widthIn(max = MAX_WIDTH).fillMaxSize().testTag(TargetTags.LIST),
            contentPadding = PaddingValues(start = 16.dp, top = 6.dp, end = 16.dp, bottom = 16.dp + bottomInset),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            when (state.content) {
                TargetScreenContent.LOADING -> item(key = "loading") { TargetSkeleton() }

                TargetScreenContent.NOTHING_SAVED -> item(key = "nothing") {
                    OfflineNotice(
                        stringResource(DesignR.string.now_offline_nothing),
                        Modifier.testTag(TargetTags.NOTHING_SAVED)
                    )
                }

                TargetScreenContent.NOT_FOUND -> item(key = "not-found") { TargetNotFound(actions.onShowGoals) }

                TargetScreenContent.TARGET -> {
                    state.offlineSince?.let { fetchedAt ->
                        item(key = "offline") { OfflineBanner(fetchedAt = fetchedAt, timeZone = timeZone) }
                    }
                    state.target?.let { target -> targetSections(target, actions.onOpenGoal) }
                }
            }
        }
    }
}

private fun LazyListScope.targetSections(target: TargetDetailContent, onOpenGoal: (TargetGoalContent) -> Unit) {
    item(key = "header") { TargetHeader(target.header) }
    target.risk?.let { risk -> item(key = "risk") { TargetRiskBox(risk) } }
    item(key = "progress") { TargetProgress(target) }
    item(key = "goals-heading") { TargetGoalsHeading(target.goalsSummary) }
    item(key = "goals") { TargetGoals(target.goals, onOpenGoal) }
    item(key = "footer") { TargetFooter() }
}

/** Sunken boxes in the shape of the header, the progress and the goals, read as one label. */
@Composable
private fun TargetSkeleton() {
    val label = stringResource(DesignR.string.target_loading)
    Column(
        modifier = Modifier.clearAndSetSemantics { contentDescription = label },
        verticalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        for (height in SKELETON_HEIGHTS) {
            Box(
                Modifier
                    .fillMaxWidth()
                    .height(height)
                    .background(StrideTheme.colors.surfaceSunken, MaterialTheme.shapes.large)
            )
        }
    }
}

/** The activity this context belongs to, through any wrappers. */
private tailrec fun Context.activity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.activity()
    else -> null
}

/** The tags the tests find the Target screen's parts by. */
internal object TargetTags {
    const val LIST = "target-list"
    const val NOTHING_SAVED = "target-nothing-saved"
    const val RISK = "target-risk"
    const val STALLED = "target-stalled"
    const val VALUE = "target-value"
    const val GOAL = "target-goal"
}

private val MAX_WIDTH = 640.dp
private val SKELETON_HEIGHTS = listOf(56.dp, 112.dp, 72.dp, 72.dp)
