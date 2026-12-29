package com.stridelikeaboss.feature.review

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.AgentAvatar
import com.stridelikeaboss.core.designsystem.component.AvatarSize
import com.stridelikeaboss.core.designsystem.component.OfflineBanner
import com.stridelikeaboss.core.designsystem.component.OfflineNotice
import com.stridelikeaboss.core.designsystem.component.PriorityDot
import com.stridelikeaboss.core.designsystem.component.StatusTone
import com.stridelikeaboss.core.designsystem.component.StrideNotice
import com.stridelikeaboss.core.designsystem.component.TonePill
import com.stridelikeaboss.core.designsystem.component.currentLocale
import com.stridelikeaboss.core.designsystem.component.wrapping
import java.util.TimeZone

/**
 * The review of [taskId] over [viewModel], with [ReviewEffects] around it: a
 * file opens through [onOpenFile], and the task id goes to [onOpenOnWeb] for
 * Approve on tablet or web. J and K go to [onShow] with the review beside
 * this one in [queue], and [covered] says a sheet of the shell's is open.
 */
@Composable
public fun ReviewRoute(
    viewModel: ReviewViewModel,
    changes: RequestChangesViewModel,
    diff: DiffViewModel,
    queue: ReviewQueueViewModel,
    taskId: Int,
    covered: Boolean,
    onOpenFile: (ReviewFile) -> Unit,
    onNext: () -> Unit,
    onShow: (Int) -> Unit,
    onSeePlans: () -> Unit,
    onOpenOnWeb: (Int) -> Unit,
    modifier: Modifier = Modifier
) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    val waiting by queue.uiState.collectAsStateWithLifecycle()
    val sheet by changes.uiState.collectAsStateWithLifecycle()
    KeepFiles(diff, taskId, deciding = sheet.open || state.hasAnswer)
    ReviewEffects(viewModel, changes, taskId, onOpenFile, onNext, onSeePlans, onOpenOnWeb)
    ReviewScreen(
        state = state,
        onOpenFile = viewModel::openFile,
        onReload = viewModel::reload,
        onDecide = viewModel::decide,
        onDismissProblem = viewModel::dismissProblem,
        onDismissPlan = viewModel::dismissPlan,
        onNext = viewModel::next,
        onSeePlans = viewModel::seePlans,
        onOpenOnWeb = viewModel::openOnWeb,
        modifier = modifier,
        shortcuts = state.shortcuts(taskId, waiting, blocked = covered || sheet.open),
        onShow = onShow
    )
}

/**
 * The files the workspace left in [diff] when its window folded: they stay
 * while the person is [deciding], for the workspace to come back to once it
 * unfolds, and a picked file stays until the review is left, the sheet
 * cancelled or not. They go otherwise, since the phone's review shows none,
 * and a file an ended process left goes with the review.
 */
@Composable
private fun KeepFiles(diff: DiffViewModel, taskId: Int, deciding: Boolean) {
    val activity = LocalContext.current.activity()
    var picked by rememberSaveable(taskId) { mutableStateOf(false) }
    if (deciding || picked) {
        DisposableEffect(diff, activity, taskId) {
            diff.enter(taskId)
            picked = picked || diff.hasPicked(taskId)
            onDispose { diff.leave(taskId, activity?.isChangingConfigurations == true) }
        }
    } else {
        LaunchedEffect(diff, taskId) { diff.closeBeside() }
        DisposableEffect(diff, activity, taskId) {
            onDispose { diff.release(taskId, activity?.isChangingConfigurations == true) }
        }
    }
}

/**
 * The AndroidReview board: the verdicts first, then the checks and the
 * files, with the decision bar pinned under them, or after the files at the
 * largest text sizes (AndroidLargestText). The Approved toast and the plan
 * notice float over the list's foot, as AndroidApprove draws them.
 */
@Composable
internal fun ReviewScreen(
    state: ReviewUiState,
    onOpenFile: (ReviewFileRow) -> Unit,
    onReload: () -> Unit,
    onDecide: (ReviewDecision) -> Unit,
    onDismissProblem: () -> Unit,
    onDismissPlan: () -> Unit,
    onNext: () -> Unit,
    onSeePlans: () -> Unit,
    onOpenOnWeb: () -> Unit,
    modifier: Modifier = Modifier,
    timeZone: TimeZone = TimeZone.getDefault(),
    shortcuts: ReviewShortcuts = ReviewShortcuts(),
    onShow: (Int) -> Unit = {}
) {
    val largest = LocalDensity.current.fontScale >= LARGEST_SCALE
    val pinned = state.pinsBar(largest)
    val bottomInset = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    Column(
        modifier.fillMaxSize().reviewShortcuts(shortcuts, ReviewShortcutActions(onShow, onDecide = onDecide)),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.BottomCenter) {
            ReviewList(
                state,
                largest,
                if (pinned) 0.dp else bottomInset,
                timeZone,
                ReviewItemActions(onOpenFile, onReload, onDecide, onOpenOnWeb, onDismissProblem)
            )
            val floating = Modifier
                .widthIn(max = MAX_WIDTH)
                .padding(start = 12.dp, end = 12.dp, bottom = 12.dp + if (pinned) 0.dp else bottomInset)
            state.approved?.let { approved -> ApprovedToast(approved, onNext, floating) }
            state.changesRequested?.let { sent -> ChangesRequestedToast(sent, onNext, floating) }
            if (state.planRequired) PlanNotice(onSeePlans, onDismissPlan, floating)
        }
        if (pinned) ActionBar(state, onDecide, onOpenOnWeb)
    }
}

@Composable
private fun ReviewList(
    state: ReviewUiState,
    largest: Boolean,
    bottomInset: Dp,
    timeZone: TimeZone,
    actions: ReviewItemActions
) {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        LazyColumn(
            modifier = Modifier.widthIn(max = MAX_WIDTH).fillMaxSize().testTag(ReviewTags.LIST),
            contentPadding = listPadding(bottomInset),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            state.offlineSince?.let { fetchedAt ->
                item(key = "offline") { OfflineBanner(fetchedAt = fetchedAt, timeZone = timeZone) }
            }
            when (state.content) {
                ReviewScreenContent.LOADING -> item(key = "loading") { ReviewSkeleton() }

                ReviewScreenContent.NOTHING_SAVED -> item(key = "nothing") {
                    OfflineNotice(
                        stringResource(DesignR.string.now_offline_nothing),
                        Modifier.testTag(ReviewTags.NOTHING_SAVED)
                    )
                }

                ReviewScreenContent.UNAVAILABLE -> item(key = "unavailable") { ReviewUnavailable() }

                ReviewScreenContent.REVIEW -> state.review?.let { review ->
                    reviewItems(
                        review,
                        state,
                        largest,
                        actions
                    )
                }
            }
        }
    }
}

/** What the review's items send back. */
private class ReviewItemActions(
    val onOpenFile: (ReviewFileRow) -> Unit,
    val onReload: () -> Unit,
    val onDecide: (ReviewDecision) -> Unit,
    val onOpenOnWeb: () -> Unit,
    val onDismissProblem: () -> Unit
)

private fun androidx.compose.foundation.lazy.LazyListScope.reviewItems(
    review: ReviewContent,
    state: ReviewUiState,
    largest: Boolean,
    actions: ReviewItemActions
) {
    item(key = "header") { ReviewHeader(review, HEADER_PADDING) }
    state.notice?.let { notice -> item(key = "notice") { Conflict(notice, state, actions.onReload) } }
    state.problemText?.let { problem ->
        item(key = "problem") { ApproveProblemNotice(problem, actions.onDismissProblem) }
    }
    state.largeChangeText?.let { size -> item(key = "large") { LargeChangeNotice(size) } }
    for (section in review.sections) {
        item(key = section.name) {
            when (section) {
                ReviewSectionKind.SUMMARY -> SummarySection(review)
                ReviewSectionKind.VERDICTS -> VerdictsSection(review, largest)
                ReviewSectionKind.CHECKS -> ChecksSection(review, largest)
                ReviewSectionKind.FILES -> FilesSection(review, largest, actions.onOpenFile)
            }
        }
    }
    if (state.inlinesActions(largest)) {
        item(key = "actions") {
            InlineActions(state, actions.onDecide, actions.onOpenOnWeb)
        }
    }
}

/** The identifier, priority and pills, then the title and who did the work in how long. */
@Composable
internal fun ReviewHeader(review: ReviewContent, modifier: Modifier = Modifier) {
    val colors = StrideTheme.colors
    val locale = currentLocale()
    val holdsUp = remember(review, locale) { review.holdsUpText(locale) }
    val details = remember(review, locale) { review.detailsText(locale) }
    Column(
        modifier = modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(6.dp)
    ) {
        FlowRow(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
            itemVerticalAlignment = Alignment.CenterVertically
        ) {
            Text(text = review.review.identifier, style = StrideTextStyles.code, color = colors.ink3)
            review.priority?.let { priority -> PriorityDot(priority) }
            TonePill(stringResource(DesignR.string.tab_review), StatusTone.Review)
            holdsUp?.let { text ->
                Spacer(Modifier.weight(1f))
                TonePill(reviewString(text), StatusTone.Blocked)
            }
        }
        Text(
            text = review.review.title,
            style = StrideTextStyles.title.wrapping(),
            color = MaterialTheme.colorScheme.onSurface,
            modifier = Modifier.semantics { heading() }.testTag(ReviewTags.TITLE)
        )
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            review.agent?.let { agent -> AgentAvatar(agent, size = AvatarSize.Small) }
            val detailText = details?.let { text -> reviewString(text) }
            Text(
                text = buildAnnotatedString {
                    review.review.agent?.let { name -> withStyle(SpanStyle(color = colors.ink2)) { append(name) } }
                    detailText?.let(::append)
                },
                style = StrideTextStyles.footnote.wrapping(),
                color = colors.ink3
            )
        }
    }
}

/** A 409's notice: who decided and when, or that a new version came, with Reload. */
@Composable
internal fun Conflict(notice: ReviewNotice, state: ReviewUiState, onReload: () -> Unit) {
    val locale = currentLocale()
    val decided = remember(notice, state.now, locale) { notice.decidedText(state.now, locale) }
    StrideNotice(
        title = reviewString(notice.title),
        text = reviewString(notice.message),
        tone = StatusTone.Review,
        detail = decided,
        action = reloadAction(notice.reloads, onReload),
        modifier = Modifier.testTag(ReviewTags.NOTICE)
    )
}

private fun reloadAction(reloads: Boolean, onReload: () -> Unit): (@Composable () -> Unit)? =
    if (reloads) ({ ReloadButton(onReload) }) else null

/** The Resubmitted notice's Reload: an outlined pill, 36 dp drawn in a 48 dp touch area. */
@Composable
private fun ReloadButton(onReload: () -> Unit) {
    OutlinedButton(
        onClick = onReload,
        shape = CircleShape,
        colors = outlinedColors(),
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline),
        contentPadding = PaddingValues(horizontal = 14.dp),
        modifier = Modifier.heightIn(min = 36.dp).testTag(ReviewTags.RELOAD)
    ) {
        Text(
            text = stringResource(DesignR.string.review_reload),
            style = MaterialTheme.typography.labelLarge.wrapping()
        )
    }
}

/** Sunken blocks in the shape of the header and the first sections, read as one label. */
@Composable
internal fun ReviewSkeleton() {
    val label = stringResource(DesignR.string.review_loading)
    Column(
        modifier = Modifier.fillMaxWidth().clearAndSetSemantics {
            contentDescription = label
            testTag = ReviewTags.LOADING
        },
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

/** A 404: the review is no longer the person's to decide. */
@Composable
internal fun ReviewUnavailable() {
    Text(
        text = stringResource(DesignR.string.review_unavailable),
        color = StrideTheme.colors.ink2,
        style = MaterialTheme.typography.bodyLarge.wrapping(),
        textAlign = TextAlign.Center,
        modifier = Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 64.dp).testTag(ReviewTags.UNAVAILABLE)
    )
}

/** The tags the screen's tests find its parts by. */
internal object ReviewTags {
    const val LIST = "review-list"
    const val TITLE = "review-title"
    const val NOTICE = "review-notice"
    const val RELOAD = "review-reload"
    const val SUMMARY = "review-summary"
    const val VERDICTS = "review-verdicts"
    const val TILE = "review-tile"
    const val FAILED_NOTE = "review-failed-note"
    const val CHECKS = "review-checks"
    const val CHECK_ROW = "review-check-row"
    const val FILES = "review-files"
    const val FILE_ROW = "review-file-row"
    const val ACTION_BAR = "review-action-bar"
    const val INLINE_ACTIONS = "review-inline-actions"
    const val REQUEST_CHANGES = "review-request-changes"
    const val APPROVE = "review-approve"
    const val OPEN_ON_WEB = "review-open-on-web"
    const val LOADING = "review-loading"
    const val NOTHING_SAVED = "review-nothing-saved"
    const val UNAVAILABLE = "review-unavailable"
    const val APPROVED = "review-approved"
    const val NEXT = "review-next"
    const val PLAN = "review-plan"
    const val SEE_PLANS = "review-see-plans"
    const val LARGE = "review-large"
    const val PROBLEM = "review-problem"
    const val NEEDS_CONNECTION = "review-needs-connection"
    const val CHANGES_SHEET = "review-changes-sheet"
    const val CHANGES_FIELD = "review-changes-field"
    const val CHANGES_CHIP = "review-changes-chip"
    const val CHANGES_MESSAGE = "review-changes-message"
    const val CHANGES_CANCEL = "review-changes-cancel"
    const val CHANGES_SEND = "review-changes-send"
    const val CHANGES_SENT = "review-changes-sent"
}

/** From this font scale the bar scrolls with the content, as AndroidLargestText draws it. */
internal const val LARGEST_SCALE = 1.5f

/** The widest the queue's list and a review's content and buttons grow on a tablet. */
internal val MAX_WIDTH = 640.dp

/** The list's padding, with the navigation bar's inset under it when no pinned bar takes that inset. */
private fun listPadding(bottomInset: Dp): PaddingValues =
    PaddingValues(start = 16.dp, end = 16.dp, bottom = 16.dp + bottomInset)

/** The phone's `.scroll` header sits 2 dp inside the cards under it. */
private val HEADER_PADDING = Modifier.padding(start = 2.dp, end = 2.dp, top = 4.dp, bottom = 2.dp)

private val SKELETON_HEIGHTS = listOf(96.dp, 120.dp, 140.dp)
