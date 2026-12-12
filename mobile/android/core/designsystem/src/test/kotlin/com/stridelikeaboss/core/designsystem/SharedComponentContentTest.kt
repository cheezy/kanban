package com.stridelikeaboss.core.designsystem

import android.icu.text.MeasureFormat
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.component.AgentAvatarContent
import com.stridelikeaboss.core.designsystem.component.AgentFamily
import com.stridelikeaboss.core.designsystem.component.AvatarSize
import com.stridelikeaboss.core.designsystem.component.DecisionKind
import com.stridelikeaboss.core.designsystem.component.DiffLineContent
import com.stridelikeaboss.core.designsystem.component.DiffLineKind
import com.stridelikeaboss.core.designsystem.component.ElapsedTime
import com.stridelikeaboss.core.designsystem.component.GoalContent
import com.stridelikeaboss.core.designsystem.component.GoalCount
import com.stridelikeaboss.core.designsystem.component.HighlightClass
import com.stridelikeaboss.core.designsystem.component.HighlightedSpan
import com.stridelikeaboss.core.designsystem.component.Priority
import com.stridelikeaboss.core.designsystem.component.ProgressCounts
import com.stridelikeaboss.core.designsystem.component.ProgressSegment
import com.stridelikeaboss.core.designsystem.component.ReviewQueueCardContent
import com.stridelikeaboss.core.designsystem.component.ReviewSizeLabel
import com.stridelikeaboss.core.designsystem.component.StatusTone
import com.stridelikeaboss.core.designsystem.component.TargetStatus
import com.stridelikeaboss.core.designsystem.component.Verdict
import com.stridelikeaboss.core.designsystem.component.VerdictSection
import com.stridelikeaboss.core.designsystem.component.VerdictState
import com.stridelikeaboss.core.designsystem.component.WaitTone
import com.stridelikeaboss.core.designsystem.component.progressFraction
import java.time.Duration
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** The shared components' content: what they compute before anything is drawn. */
@RunWith(AndroidJUnit4::class)
class SharedComponentContentTest {
    @Test
    fun `progress counts clamp to the total`() {
        val counts = ProgressCounts(total = 5, done = 4, review = 3, doing = 2, blocked = 1)
        assertEquals(
            listOf(4, 1, 0, 0, 0),
            listOf(counts.done, counts.review, counts.doing, counts.blocked, counts.toDo)
        )
        val negative = ProgressCounts(total = -2, done = -1)
        assertEquals(listOf(0, 0), listOf(negative.total, negative.done))
        assertEquals(5, ProgressCounts(total = 5, done = 7).done)
    }

    @Test
    fun `progress counts leave out the empty segments in their order`() {
        val kinds = ProgressCounts(total = 9, done = 4, doing = 2, blocked = 1).segments.map { it.kind }
        assertEquals(
            listOf(
                ProgressSegment.Kind.Done,
                ProgressSegment.Kind.Doing,
                ProgressSegment.Kind.Blocked,
                ProgressSegment.Kind.ToDo
            ),
            kinds
        )
        assertEquals(emptyList<ProgressSegment>(), ProgressCounts(total = 0).segments)
    }

    @Test
    fun `segment widths fill the bar in proportion`() {
        val segments =
            listOf(ProgressSegment(ProgressSegment.Kind.Done, 1), ProgressSegment(ProgressSegment.Kind.ToDo, 3))
        val widths = ProgressSegment.widths(segments, width = 103f, gap = 3f)
        assertEquals(listOf(25f, 75f), widths)
    }

    @Test
    fun `a one task segment beside many is never narrower than the gap`() {
        val segments =
            listOf(ProgressSegment(ProgressSegment.Kind.Blocked, 1), ProgressSegment(ProgressSegment.Kind.ToDo, 999))
        val widths = ProgressSegment.widths(segments, width = 103f, gap = 3f)
        assertEquals(3f, widths[0])
        assertEquals(103f, widths.sum() + 3f, 0.001f)
    }

    @Test
    fun `segment widths are empty with no tasks`() {
        assertEquals(emptyList<Float>(), ProgressSegment.widths(emptyList(), width = 100f, gap = 3f))
        val empty = listOf(ProgressSegment(ProgressSegment.Kind.Done, 0))
        assertEquals(emptyList<Float>(), ProgressSegment.widths(empty, width = 100f, gap = 3f))
    }

    @Test
    fun `a bar with no tasks draws one outlined to-do piece`() {
        assertEquals(listOf(ProgressSegment(ProgressSegment.Kind.ToDo, 1)), ProgressCounts(total = 0).pieces)
        val counts = ProgressCounts(total = 9, done = 4, doing = 2)
        assertEquals(counts.segments, counts.pieces)
        assertEquals(
            listOf(ProgressSegment.Kind.ToDo),
            ProgressSegment.Kind.entries.filter { kind -> kind.outlined }
        )
    }

    @Test
    fun `the done fraction is the share of tasks done and 0 with none`() {
        assertEquals(0f, ProgressCounts(total = 0).doneFraction)
        assertEquals(0.25f, ProgressCounts(total = 8, done = 2).doneFraction)
        assertEquals(1f, ProgressCounts(total = 3, done = 3).doneFraction)
    }

    @Test
    fun `a decision shows a holds up pill only when it holds up a task`() {
        assertEquals(3, SharedComponentSamples.review.holdsUpPill)
        assertNull(SharedComponentSamples.readyEmpty.holdsUpPill)
        assertNull(SharedComponentSamples.readyEmpty.copy(holdsUp = -1).holdsUpPill)
    }

    @Test
    fun `each decision kind takes its status colour`() {
        val colors = StrideColors.Light
        assertEquals(
            listOf(colors.stReview, colors.stReady, colors.stDoing, colors.stBlocked, colors.stBacklog),
            listOf(
                DecisionKind.Review,
                DecisionKind.Released,
                DecisionKind.ClaimExpired,
                DecisionKind.HookFailed,
                DecisionKind.ReadyEmpty
            ).map { kind -> kind.color(colors) }
        )
        assertEquals(5, DecisionKind.entries.size)
    }

    @Test
    fun `a person's avatar is a circle and an agent's a rounded square`() {
        assertEquals(CircleShape, AgentAvatarContent("Sam Rivera", isPerson = true).shape(AvatarSize.Small))
        assertEquals(RoundedCornerShape(5.dp), AgentAvatarContent("Claude").shape(AvatarSize.Small))
        assertEquals(RoundedCornerShape(8.dp), AgentAvatarContent("Claude").shape(AvatarSize.Regular))
    }

    @Test
    fun `the API's verdicts, line kinds and span classes map to their own`() {
        val verdicts = mapOf(
            "passed" to VerdictState.Passed,
            "failed" to VerdictState.Failed,
            "skipped" to VerdictState.NotAssessed
        )
        val kinds =
            mapOf(
                "add" to DiffLineKind.Added,
                "del" to DiffLineKind.Removed,
                "hunk" to DiffLineKind.Hunk,
                "ctx" to DiffLineKind.Context
            )
        val classes =
            mapOf(
                "keyword" to HighlightClass.Keyword,
                "function" to HighlightClass.Function,
                "string" to HighlightClass.StringLiteral,
                "atom" to HighlightClass.Atom,
                "comment" to HighlightClass.Comment,
                "module" to HighlightClass.Module,
                "number" to HighlightClass.NumberLiteral,
                "operator" to HighlightClass.Operator,
                "Keyword" to HighlightClass.Plain
            )
        val failures =
            verdicts.filter { (api, state) -> VerdictState.fromApi(api) != state }.keys +
                kinds.filter { (api, kind) -> DiffLineKind.fromApi(api) != kind }.keys +
                classes.filter { (api, span) -> HighlightClass.fromApi(api) != span }.keys
        assertEquals(emptyList<String>(), failures.toList())
    }

    @Test
    fun `the API's priorities, target statuses and decision kinds map to their own and an unknown one to none`() {
        val priorities =
            mapOf(
                "low" to Priority.Low,
                "medium" to Priority.Medium,
                "high" to Priority.High,
                "critical" to Priority.Critical,
                "urgent" to null,
                null to null
            )
        val statuses =
            mapOf(
                "on_track" to TargetStatus.OnTrack,
                "at_risk" to TargetStatus.AtRisk,
                "missed" to TargetStatus.Missed,
                "complete" to TargetStatus.Complete,
                "Complete" to null
            )
        val kinds =
            mapOf(
                "review" to DecisionKind.Review,
                "released" to DecisionKind.Released,
                "claim_expired" to DecisionKind.ClaimExpired,
                "hook_failed" to DecisionKind.HookFailed,
                "ready_empty" to DecisionKind.ReadyEmpty,
                "blocked" to null
            )
        val failures =
            priorities.filter { (api, priority) -> Priority.fromApi(api) != priority }.keys +
                statuses.filter { (api, status) -> TargetStatus.fromApi(api) != status }.keys +
                kinds.filter { (api, kind) -> DecisionKind.fromApi(api) != kind }.keys
        assertEquals(emptyList<String?>(), failures.toList())
    }

    @Test
    fun `a person's initials are the first and last word's first letters`() {
        assertEquals("SR", AgentAvatarContent("Sam Q Rivera", isPerson = true).initials(Locale.ENGLISH))
        assertEquals("S", AgentAvatarContent("sam", isPerson = true).initials(Locale.ENGLISH))
    }

    @Test
    fun `an agent's initials are its first word's first two letters`() {
        assertEquals("CL", AgentAvatarContent("Claude Opus 5.5").initials(Locale.ENGLISH))
        assertEquals("GO", AgentAvatarContent("5 goose").initials(Locale.ENGLISH))
    }

    @Test
    fun `initials keep a letter outside the basic plane whole and upper-case in the locale`() {
        assertEquals("𐐀R", AgentAvatarContent("𐐨 Rivera", isPerson = true).initials(Locale.ENGLISH))
        assertEquals("İŞ", AgentAvatarContent("işçi").initials(Locale.forLanguageTag("tr")))
    }

    @Test
    fun `a name with no letters has no initials`() {
        assertNull(AgentAvatarContent("42 · 7").initials(Locale.ENGLISH))
        assertNull(AgentAvatarContent("", isPerson = true).initials(Locale.ENGLISH))
    }

    @Test
    fun `an avatar's family follows its maker's name`() {
        val families =
            listOf("Claude Opus", "OpenAI Codex", "Cursor", "Aider", "Goose").map {
                AgentFamily.of(it, isPerson = false)
            }
        assertEquals(
            listOf(
                AgentFamily.Claude,
                AgentFamily.Codex,
                AgentFamily.Cursor,
                AgentFamily.Aider,
                AgentFamily.OtherAgent
            ),
            families
        )
        assertEquals(AgentFamily.Person, AgentFamily.of("Claude Person", isPerson = true))
    }

    @Test
    fun `a removed line shows its old number and every other line its new one`() {
        assertEquals(
            41,
            DiffLineContent(DiffLineKind.Removed, oldNumber = 41, newNumber = 99, spans = emptyList()).shownNumber
        )
        assertEquals(
            99,
            DiffLineContent(DiffLineKind.Added, oldNumber = 41, newNumber = 99, spans = emptyList()).shownNumber
        )
        assertEquals(41, DiffLineContent(DiffLineKind.Added, oldNumber = 41, spans = emptyList()).shownNumber)
        assertEquals(99, DiffLineContent(DiffLineKind.Removed, newNumber = 99, spans = emptyList()).shownNumber)
    }

    @Test
    fun `a line number is never grouped`() {
        val line = DiffLineContent(DiffLineKind.Context, newNumber = 12030, spans = listOf(HighlightedSpan("x")))
        assertEquals("12030", line.number(Locale.ENGLISH))
        assertNull(DiffLineContent(DiffLineKind.Hunk, spans = emptyList()).number(Locale.ENGLISH))
    }

    @Test
    fun `a goal's counts come in order with their tones and which TalkBack reads, without zeros or a failed hook`() {
        val goal =
            GoalContent("G1", "Goal", ProgressCounts(total = 4, doing = 2), waitingOnYou = 3, hookFailed = true)
        assertEquals(listOf(GoalCount.WaitingOnYou(3), GoalCount.InProgress(2)), goal.counts)
        assertEquals(listOf(StatusTone.Review, StatusTone.Doing), goal.counts.map(GoalCount::tone))
        assertEquals(listOf(true, false), goal.counts.map(GoalCount::read))
        assertEquals(
            emptyList<GoalCount>(),
            GoalContent("G1", "Goal", ProgressCounts(total = 4), hookFailed = true).counts
        )
    }

    @Test
    fun `a goal's fraction keeps its done count in the text's ink and draws the rest in ink-3`() {
        val fraction = progressFraction("12/30", StrideColors.Light.ink3)
        assertEquals("12/30", fraction.text)
        val rest = fraction.spanStyles.single()
        assertEquals("/30", fraction.text.substring(rest.start, rest.end))
        assertEquals(StrideColors.Light.ink3, rest.item.color)
        assertEquals(FontWeight.Normal, rest.item.fontWeight)
    }

    @Test
    fun `a fraction that does not start with its done count is all in ink-3`() {
        val fraction = progressFraction("/30", StrideColors.Dark.ink3)
        val rest = fraction.spanStyles.single()
        assertEquals(0 to 3, rest.start to rest.end)
        assertEquals(StrideColors.Dark.ink3, rest.item.color)
    }

    @Test
    fun `elapsed time gives the largest whole unit`() {
        val narrow = MeasureFormat.FormatWidth.NARROW
        assertEquals("59m", ElapsedTime.text(Duration.ofMinutes(59), Locale.ENGLISH, narrow))
        assertEquals("1h", ElapsedTime.text(Duration.ofMinutes(60), Locale.ENGLISH, narrow))
        assertEquals("1d", ElapsedTime.text(Duration.ofHours(24), Locale.ENGLISH, narrow))
        assertTrue(
            ElapsedTime.text(Duration.ofHours(47), Locale.ENGLISH, MeasureFormat.FormatWidth.WIDE).startsWith("1 day")
        )
    }

    @Test
    fun `a queue card shows the holds up pill only for a review that holds something up`() {
        assertNull(ReviewQueueCardContent("W1", "Title").holdsUpPill)
        assertEquals(2, ReviewQueueCardContent("W1", "Title", holdsUp = 2).holdsUpPill)
    }

    @Test
    fun `a queue card's size row shows when it has a pill, a size or a file count`() {
        assertFalse(ReviewQueueCardContent("W1", "Title").showsSizeRow)
        assertTrue(ReviewQueueCardContent("W1", "Title", holdsUp = 1).showsSizeRow)
        assertTrue(ReviewQueueCardContent("W1", "Title", size = ReviewSizeLabel.Large).showsSizeRow)
        assertTrue(ReviewQueueCardContent("W1", "Title", files = 0).showsSizeRow)
    }

    @Test
    fun `each verdict section has a short name of its own for the tablet row`() {
        val shorts = VerdictSection.entries.map { section -> section.short }

        assertEquals(shorts.distinct(), shorts)
        assertTrue(VerdictSection.entries.none { section -> section.short == section.label })
    }

    @Test
    fun `the testing section's pill reads Tests while its name stays Testing`() {
        assertEquals(R.string.verdict_section_pill_testing_strategy, VerdictSection.TestingStrategy.pill)
        assertEquals(R.string.verdict_section_testing_strategy, VerdictSection.TestingStrategy.label)
    }

    @Test
    fun `every other section's pill reads its name`() {
        val others = VerdictSection.entries - VerdictSection.TestingStrategy

        assertEquals(others.map { section -> section.label }, others.map { section -> section.pill })
    }

    @Test
    fun `a large change's tablet note says where it can be approved`() {
        assertEquals(R.string.review_queue_approve_here, ReviewSizeLabel.Large.note)
        assertEquals(R.string.review_queue_too_large_phone, ReviewSizeLabel.TooLargeForPhone.note)
    }

    @Test
    fun `a large change that offers no action is marked large with no note on the tablet`() {
        assertEquals(R.string.review_queue_large, ReviewSizeLabel.LargeWithoutActions.label)
        assertNull(ReviewSizeLabel.LargeWithoutActions.note)
    }

    @Test
    fun `only a long wait is read out as one`() {
        assertNull(WaitTone.Recent.reading)
        assertEquals(R.string.decision_age_long, WaitTone.Long.reading)
    }

    @Test
    fun `a long wait is drawn in the blocked colour and a recent one in ink-3`() {
        assertEquals(StrideColors.Light.stBlocked, WaitTone.Long.ink(StrideColors.Light))
        assertEquals(StrideColors.Light.ink3, WaitTone.Recent.ink(StrideColors.Light))
    }

    @Test
    fun `a review whose every section passed gives its one pill the count of sections`() {
        val passed = Verdict(VerdictSection.Patterns, VerdictState.Passed)
        val content = ReviewQueueCardContent(
            "W1",
            "Title",
            verdicts = listOf(passed, passed.copy(section = VerdictSection.TestingStrategy))
        )

        assertEquals(2, content.allPassed)
    }

    @Test
    fun `a review with one section that did not pass has no one pass pill`() {
        val passed = Verdict(VerdictSection.Patterns, VerdictState.Passed)
        val failed = Verdict(VerdictSection.TestingStrategy, VerdictState.Failed)
        val unassessed = Verdict(VerdictSection.TestingStrategy, VerdictState.NotAssessed)

        assertNull(ReviewQueueCardContent("W1", "Title", verdicts = listOf(passed, failed)).allPassed)
        assertNull(ReviewQueueCardContent("W1", "Title", verdicts = listOf(passed, unassessed)).allPassed)
    }

    @Test
    fun `a single passed section keeps its own pill rather than an All 1 pill`() {
        val passed = Verdict(VerdictSection.Patterns, VerdictState.Passed)

        assertNull(ReviewQueueCardContent("W1", "Title", verdicts = listOf(passed)).allPassed)
        assertNull(ReviewQueueCardContent("W1", "Title").allPassed)
    }

    @Test
    fun `a negative wait reads as no time`() {
        assertEquals("0m", ElapsedTime.text(Duration.ofMinutes(-5), Locale.ENGLISH, MeasureFormat.FormatWidth.NARROW))
    }
}
