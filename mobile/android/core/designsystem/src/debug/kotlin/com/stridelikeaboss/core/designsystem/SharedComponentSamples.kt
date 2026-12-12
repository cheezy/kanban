package com.stridelikeaboss.core.designsystem

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.component.AgentAvatar
import com.stridelikeaboss.core.designsystem.component.AgentAvatarContent
import com.stridelikeaboss.core.designsystem.component.AvatarSize
import com.stridelikeaboss.core.designsystem.component.CountBadge
import com.stridelikeaboss.core.designsystem.component.DecisionCard
import com.stridelikeaboss.core.designsystem.component.DecisionCardContent
import com.stridelikeaboss.core.designsystem.component.DecisionKind
import com.stridelikeaboss.core.designsystem.component.DiffLine
import com.stridelikeaboss.core.designsystem.component.DiffLineContent
import com.stridelikeaboss.core.designsystem.component.DiffLineKind
import com.stridelikeaboss.core.designsystem.component.GoalContent
import com.stridelikeaboss.core.designsystem.component.GoalSection
import com.stridelikeaboss.core.designsystem.component.HighlightClass
import com.stridelikeaboss.core.designsystem.component.HighlightedSpan
import com.stridelikeaboss.core.designsystem.component.OfflineBanner
import com.stridelikeaboss.core.designsystem.component.Priority
import com.stridelikeaboss.core.designsystem.component.PriorityDot
import com.stridelikeaboss.core.designsystem.component.ProgressCounts
import com.stridelikeaboss.core.designsystem.component.ReviewQueueCard
import com.stridelikeaboss.core.designsystem.component.ReviewQueueCardContent
import com.stridelikeaboss.core.designsystem.component.ReviewQueueRow
import com.stridelikeaboss.core.designsystem.component.ReviewSizeLabel
import com.stridelikeaboss.core.designsystem.component.StatusPill
import com.stridelikeaboss.core.designsystem.component.StrideProgressBar
import com.stridelikeaboss.core.designsystem.component.TargetStatus
import com.stridelikeaboss.core.designsystem.component.Verdict
import com.stridelikeaboss.core.designsystem.component.VerdictPill
import com.stridelikeaboss.core.designsystem.component.VerdictSection
import com.stridelikeaboss.core.designsystem.component.VerdictState
import com.stridelikeaboss.core.designsystem.component.WaitTone
import java.time.Duration
import java.time.Instant
import java.util.TimeZone

/**
 * Fixed content for the shared components' previews and tests: no clock, no
 * network, no default locale. It lives in the debug source set, which the JVM
 * tests compile with and a release build leaves out.
 */
internal object SharedComponentSamples {
    const val GALLERY = "gallery"
    const val SERVER_TEXT = "**bold** [a link](https://example.com) `code`"

    val fetchedAt: Instant = Instant.parse("2026-11-18T09:41:00Z")
    val utc: TimeZone = TimeZone.getTimeZone("UTC")

    /** One digit, two, a thousands separator, and zero, which shows nothing. */
    val badgeCounts = listOf(4, 12, 1_234, 0)

    val verdicts =
        listOf(
            Verdict(VerdictSection.AcceptanceCriteria, VerdictState.Passed),
            Verdict(VerdictSection.TestingStrategy, VerdictState.Passed),
            Verdict(VerdictSection.Patterns, VerdictState.Failed),
            Verdict(VerdictSection.Pitfalls, VerdictState.Passed),
            Verdict(VerdictSection.SecurityConsiderations, VerdictState.NotAssessed)
        )

    val agents =
        listOf(
            AgentAvatarContent("Claude Opus 5.5"),
            AgentAvatarContent("Codex"),
            AgentAvatarContent("Cursor Agent"),
            AgentAvatarContent("Aider"),
            AgentAvatarContent("Goose"),
            AgentAvatarContent("Sam Rivera", isPerson = true)
        )

    val bars =
        listOf(
            ProgressCounts(total = 9, done = 4, review = 1, doing = 2),
            ProgressCounts(total = 6, done = 6),
            ProgressCounts(total = 5, done = 1, doing = 1, blocked = 1),
            ProgressCounts(total = 0)
        )

    val review =
        DecisionCardContent(
            kind = DecisionKind.Review,
            identifier = "W2789",
            title = "Show the reviewer's verdicts on the Now card $SERVER_TEXT",
            priority = Priority.Critical,
            holdsUp = 3,
            agent = AgentAvatarContent("Claude Opus 5.5"),
            issue = "after_doing failed: 2 tests",
            verdicts = verdicts,
            waited = Duration.ofMinutes(2)
        )

    /** A queued review with a failed section, a file count and work it holds up. */
    val queued =
        ReviewQueueCardContent(
            identifier = "W2701",
            title = "Add seat count to org admin page $SERVER_TEXT",
            priority = Priority.Critical,
            holdsUp = 3,
            agent = AgentAvatarContent("Claude Opus 5.5"),
            issue = "The member query sits in the LiveView.",
            verdicts = verdicts.take(4),
            waited = Duration.ofMinutes(2),
            files = 14
        )

    /** A queued review whose every section passed, waiting long, too large to approve on a phone. */
    val queuedLarge =
        ReviewQueueCardContent(
            identifier = "W2694",
            title = "Export billing history as CSV",
            priority = Priority.Medium,
            verdicts = verdicts.take(4).map { verdict -> verdict.copy(state = VerdictState.Passed) },
            waited = Duration.ofHours(2),
            waitTone = WaitTone.Long,
            files = 31,
            size = ReviewSizeLabel.TooLargeForPhone
        )

    val readyEmpty = DecisionCardContent(kind = DecisionKind.ReadyEmpty, identifier = "G557", title = "Ready is empty")

    val released =
        DecisionCardContent(
            kind = DecisionKind.Released,
            identifier = "W2790",
            title = "Archive the finished goals",
            holdsUp = 3,
            waited = Duration.ofHours(3)
        )

    val waitingGoal =
        GoalContent(
            identifier = "G541",
            title = "Native mobile apps",
            progress = ProgressCounts(total = 9, done = 4, review = 2, doing = 1),
            waitingOnYou = 2
        )

    val failedGoal =
        GoalContent(
            identifier = "G542",
            title = "Paying organizations with seats, invoices and a billing portal",
            progress = ProgressCounts(total = 5, done = 1, doing = 1, blocked = 1),
            hookFailed = true
        )

    val goals = listOf(waitingGoal, failedGoal)

    val hunk = DiffLineContent(DiffLineKind.Hunk, spans = listOf(HighlightedSpan("@@ -40,3 +40,4 @@")))
    val context =
        DiffLineContent(
            DiffLineKind.Context,
            oldNumber = 1200,
            newNumber = 1203,
            spans = listOf(HighlightedSpan("  end"))
        )
    val removed =
        DiffLineContent(
            DiffLineKind.Removed,
            oldNumber = 41,
            newNumber = 99,
            spans = listOf(
                HighlightedSpan("def ", HighlightClass.Keyword),
                HighlightedSpan("old_name", HighlightClass.Function)
            )
        )
    val added =
        DiffLineContent(
            DiffLineKind.Added,
            newNumber = 42,
            spans =
                listOf(
                    HighlightedSpan("def ", HighlightClass.Keyword),
                    HighlightedSpan("new_name", HighlightClass.Function),
                    HighlightedSpan("(task, opts), do: Map.put(task, ", HighlightClass.Plain),
                    HighlightedSpan(":status", HighlightClass.Atom),
                    HighlightedSpan(", ", HighlightClass.Operator),
                    HighlightedSpan(
                        "\"a long string that runs past the edge of the phone\"",
                        HighlightClass.StringLiteral
                    ),
                    HighlightedSpan(")", HighlightClass.Plain)
                )
        )
    val comment =
        DiffLineContent(
            DiffLineKind.Context,
            oldNumber = 43,
            newNumber = 43,
            spans = listOf(HighlightedSpan("# $SERVER_TEXT", HighlightClass.Comment))
        )
    val modules =
        DiffLineContent(
            DiffLineKind.Context,
            oldNumber = 44,
            newNumber = 44,
            spans =
                listOf(
                    HighlightedSpan("Kanban.Tasks", HighlightClass.Module),
                    HighlightedSpan(".limit(", HighlightClass.Plain),
                    HighlightedSpan("500", HighlightClass.NumberLiteral),
                    HighlightedSpan(")", HighlightClass.Plain)
                )
        )
}

/** Every pill, dot, avatar, bar and the banner, in one column for one image. */
@Composable
internal fun PillsGallery() {
    GalleryColumn {
        FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            for (verdict in SharedComponentSamples.verdicts) VerdictPill(verdict)
        }
        FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            for (status in TargetStatus.entries) StatusPill(status)
        }
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            for (priority in Priority.entries) PriorityDot(priority)
        }
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            for (count in SharedComponentSamples.badgeCounts) CountBadge(count)
        }
        for (size in AvatarSize.entries) {
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                for (agent in SharedComponentSamples.agents) AgentAvatar(agent, size = size)
            }
        }
        for (counts in SharedComponentSamples.bars) StrideProgressBar(counts)
        OfflineBanner(SharedComponentSamples.fetchedAt, timeZone = SharedComponentSamples.utc)
    }
}

/** The decision cards, a goal section and a run of diff lines, in one column for one image. */
@Composable
internal fun CardsGallery() {
    GalleryColumn {
        DecisionCard(SharedComponentSamples.review, actions = { SampleActions() })
        DecisionCard(SharedComponentSamples.readyEmpty)
        ReviewQueueCard(SharedComponentSamples.queued)
        Column(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.background)) {
            ReviewQueueRow(SharedComponentSamples.queued)
            ReviewQueueRow(SharedComponentSamples.queuedLarge)
        }
        GoalSection(SharedComponentSamples.goals)
        Column(Modifier.fillMaxWidth()) {
            with(SharedComponentSamples) {
                for (line in listOf(hunk, context, removed, added, comment, modules)) DiffLine(line)
            }
        }
    }
}

/** The components whose German labels run longest, for the narrowest phone at 200%. */
@Composable
internal fun LongGermanGallery() {
    GalleryColumn {
        DecisionCard(SharedComponentSamples.released, actions = { SampleActions() })
        ReviewQueueCard(SharedComponentSamples.queuedLarge)
        ReviewQueueRow(SharedComponentSamples.queuedLarge)
        StatusPill(TargetStatus.Complete)
        GoalSection(SharedComponentSamples.goals)
        OfflineBanner(SharedComponentSamples.fetchedAt, timeZone = SharedComponentSamples.utc)
    }
}

/** The Now board's pair of buttons, as the screen passes them to a decision card. */
@Composable
private fun RowScope.SampleActions() {
    Button(
        onClick = {},
        modifier = Modifier.weight(1f).heightIn(min = 48.dp),
        colors = StrideButtonDefaults.mainColors()
    ) {
        Text(stringResource(R.string.now_open_review), textAlign = TextAlign.Center)
    }
    OutlinedButton(onClick = {}, modifier = Modifier.weight(1f).heightIn(min = 48.dp)) {
        Text(stringResource(R.string.now_open_on_web), textAlign = TextAlign.Center)
    }
}

@Preview(name = "Pills, light")
@Composable
private fun PillsLightPreview() {
    StrideTheme(darkTheme = false) { PillsGallery() }
}

@Preview(name = "Pills, dark")
@Composable
private fun PillsDarkPreview() {
    StrideTheme(darkTheme = true) { PillsGallery() }
}

@Preview(name = "Cards, light")
@Composable
private fun CardsLightPreview() {
    StrideTheme(darkTheme = false) { CardsGallery() }
}

@Preview(name = "Cards, dark")
@Composable
private fun CardsDarkPreview() {
    StrideTheme(darkTheme = true) { CardsGallery() }
}

@Preview(name = "Largest text", fontScale = 2f, locale = "de", widthDp = 320)
@Composable
private fun LongGermanPreview() {
    StrideTheme(darkTheme = false) { LongGermanGallery() }
}

@Composable
private fun GalleryColumn(content: @Composable () -> Unit) {
    Column(
        modifier =
            Modifier
                .fillMaxWidth()
                .testTag(SharedComponentSamples.GALLERY)
                .background(MaterialTheme.colorScheme.background)
                .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) { content() }
}
