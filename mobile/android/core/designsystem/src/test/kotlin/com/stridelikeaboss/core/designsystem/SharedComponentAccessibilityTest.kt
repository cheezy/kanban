package com.stridelikeaboss.core.designsystem

import android.os.Build
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.DpRect
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.height
import androidx.compose.ui.unit.width
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.component.AgentFamily
import com.stridelikeaboss.core.designsystem.component.AvatarSize
import com.stridelikeaboss.core.designsystem.component.COUNT_BADGE_TAG
import com.stridelikeaboss.core.designsystem.component.CountBadge
import com.stridelikeaboss.core.designsystem.component.DecisionCard
import com.stridelikeaboss.core.designsystem.component.DiffLine
import com.stridelikeaboss.core.designsystem.component.DiffLineKind
import com.stridelikeaboss.core.designsystem.component.GOAL_COUNT_TAG
import com.stridelikeaboss.core.designsystem.component.GoalSection
import com.stridelikeaboss.core.designsystem.component.HighlightClass
import com.stridelikeaboss.core.designsystem.component.OfflineBanner
import com.stridelikeaboss.core.designsystem.component.OfflineNotice
import com.stridelikeaboss.core.designsystem.component.StatusTone
import com.stridelikeaboss.core.designsystem.component.StrideCard
import com.stridelikeaboss.core.designsystem.component.StrideProgressBar
import com.stridelikeaboss.core.designsystem.component.VerdictState
import java.time.Duration
import kotlin.math.abs
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.util.ReflectionHelpers

/**
 * What TalkBack reads from the shared components, the colours a diff's spans
 * take, and that server text stays plain text, with the Accessibility Test
 * Framework's checks on. Under Robolectric those checks flag nothing (a 10 dp
 * button with no label passed them), so this class asserts by hand the labels
 * and states read in words, the text contrast and the plain server text. A
 * card's 48 dp target is tested on the size of an empty card: the touch bounds
 * of any node with a click action are 48 dp, a squeezed card's too, so only the
 * laid-out size tells `Card(onClick)`, which Material keeps 48 dp tall, from a
 * card made tappable with `clickable`.
 *
 * It also measures the layout the artboards draw: a card's and a goal
 * section's content inside their 1 dp border and padding; a decision card's
 * buttons in one row 8 dp apart and 4 dp under the issue; a goal's identifier,
 * title and Hook failed pill 8 dp apart and centred on one row, the pill under
 * the row at the largest text in German, and the row as wide as its parts when
 * its width has no bound; a later goal 16 dp, a 1 dp line and 14 dp after the
 * one before; and a goal's counts, ink-3 footnotes 5 dp after their 7 dp dots
 * and 12 dp apart.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h1600dp-xhdpi")
class SharedComponentAccessibilityTest {
    @get:Rule
    val compose = createComposeRule()

    private val sdk = Build.VERSION.SDK_INT

    @Before
    fun checkAccessibility() {
        compose.enableAccessibilityChecks()
    }

    @After
    fun restoreSdk() {
        ReflectionHelpers.setStaticField(Build.VERSION::class.java, "SDK_INT", sdk)
    }

    @Test
    fun `pills and progress bars read their state in words`() {
        show { PillsGallery() }
        compose.onNodeWithContentDescription("Patterns failed").assertExists()
        compose.onNodeWithContentDescription("Acceptance passed").assertExists()
        compose.onNodeWithText("On-track").assertExists()
        compose.onNodeWithText("At-risk").assertExists()
        compose.onNodeWithText("Missed").assertExists()
        compose.onNodeWithText("Complete").assertExists()
        compose.onNodeWithContentDescription("Critical priority").assertExists()
        compose.onNodeWithContentDescription("Low priority").assertExists()
        compose.onNode(hasState("4 of 9 done, 1 in review, 2 in progress")).assertExists()
        compose.onNode(hasState("6 of 6 done")).assertExists()
        compose.onNode(hasState("No tasks yet")).assertExists()
    }

    @Test
    fun `the verdict pill reads not assessed`() {
        show { PillsGallery() }
        compose.onNodeWithContentDescription("Security not assessed").assertExists()
        assertEquals(VerdictState.NotAssessed, VerdictState.fromApi("not_assessed"))
        assertEquals(VerdictState.NotAssessed, VerdictState.fromApi(null))
        assertEquals(VerdictState.NotAssessed, VerdictState.fromApi("maybe"))
        assertEquals(VerdictState.Passed, VerdictState.fromApi("passed"))
        assertEquals(VerdictState.Failed, VerdictState.fromApi("failed"))
        assertNotEquals(VerdictState.Passed.fill(StrideColors.Light), VerdictState.NotAssessed.fill(StrideColors.Light))
        assertNotEquals(VerdictState.Failed.fill(StrideColors.Dark), VerdictState.NotAssessed.fill(StrideColors.Dark))
    }

    @Test
    fun `a diff line reads added or removed`() {
        show { DiffLines() }
        compose.onNode(
            hasContentDescription("Added, line 42") and hasText("def new_name", substring = true)
        ).assertExists()
        compose.onNode(hasContentDescription("Removed, line 41") and hasText("def old_name")).assertExists()
        compose.onNode(hasContentDescription("Line 1203") and hasText("  end")).assertExists()
        compose.onAllNodes(hasText("42", substring = true)).assertCountEquals(0)
        val hunk = compose.onNodeWithText("@@ -40,3 +40,4 @@").fetchSemanticsNode()
        assertEquals(null, hunk.config.getOrNull(SemanticsProperties.ContentDescription))
    }

    @Test
    @Config(qualifiers = "de-w411dp-h1600dp-xhdpi")
    fun `a diff line reads added or removed in German`() {
        show { DiffLines() }
        compose.onNodeWithContentDescription("Hinzugefügt, Zeile 42").assertExists()
        compose.onNodeWithContentDescription("Entfernt, Zeile 41").assertExists()
        compose.onNodeWithContentDescription("Zeile 1203").assertExists()
    }

    @Test
    fun `a highlighted span maps to its token colour`() {
        show { DiffLines() }
        val added = spanColors(SharedComponentSamples.added.spans.joinToString("") { it.text })
        assertEquals(StrideColors.Light.stReview, added["def "])
        assertEquals(StrideColors.Light.stReady, added["new_name"])
        assertEquals(StrideColors.Light.strideOrangeInk, added[":status"])
        assertEquals(StrideColors.Light.ink2, added[", "])
        assertEquals(StrideColors.Light.stDone, added["\"a long string that runs past the edge of the phone\""])
        assertEquals(StrideColors.Light.ink, added[")"])
        val modules = spanColors("Kanban.Tasks.limit(500)")
        assertEquals(StrideColors.Light.labelTeal, modules["Kanban.Tasks"])
        assertEquals(StrideColors.Light.labelOrange, modules["500"])
        assertEquals(StrideColors.Light.ink2, modules[".limit("])
        assertEquals(
            StrideColors.Light.ink3,
            spanColors("# ${SharedComponentSamples.SERVER_TEXT}")["# ${SharedComponentSamples.SERVER_TEXT}"]
        )
        assertEquals(HighlightClass.Plain, HighlightClass.fromApi("something new"))
        assertEquals(HighlightClass.StringLiteral, HighlightClass.fromApi("string"))
        assertEquals(DiffLineKind.Context, DiffLineKind.fromApi("something new"))
        assertEquals(DiffLineKind.Removed, DiffLineKind.fromApi("del"))
    }

    @Test
    fun `a tapped card opens what it stands for and a tapped goal opens that goal`() {
        var opened = ""
        show {
            Column {
                DecisionCard(SharedComponentSamples.readyEmpty, onClick = { opened = "decision" })
                GoalSection(SharedComponentSamples.goals, onOpen = { opened = it.identifier })
            }
        }
        compose.onNode(hasClickAction() and hasText("Ready is empty", substring = true)).performClick()
        assertEquals("decision", opened)
        compose.onNode(hasClickAction() and hasText("Paying organizations", substring = true)).performClick()
        assertEquals("G542", opened)
        compose.onNode(hasClickAction() and hasText("Native mobile apps", substring = true)).performClick()
        assertEquals("G541", opened)
    }

    @Test
    fun `a goal puts its identifier, title and Hook failed 8 dp apart on one row, centred on the title`() {
        show { GoalSection(listOf(SharedComponentSamples.failedGoal)) }
        val identifier = boundsOf("G542")
        val title = boundsOf(SharedComponentSamples.failedGoal.title)
        val hookFailed = boundsOf("Hook failed")
        assertEquals(8.dp, title.left - identifier.right)
        assertEquals(8.dp + PILL_PADDING, hookFailed.left - title.right)
        val middle = (title.top + title.bottom).value / 2
        assertTrue(
            "$identifier is centred on $title",
            abs((identifier.top + identifier.bottom).value / 2 - middle) < 1f
        )
        assertTrue(
            "$hookFailed is centred on $title",
            abs((hookFailed.top + hookFailed.bottom).value / 2 - middle) < 1f
        )
    }

    @Test
    @Config(qualifiers = "de-w411dp-h1600dp-xhdpi")
    fun `at the largest text in German a goal puts Hook failed unwrapped under the title at the row's start`() {
        RuntimeEnvironment.setFontScale(2f)
        show { GoalSection(listOf(SharedComponentSamples.failedGoal)) }
        val identifier = boundsOf("G542")
        val title = boundsOf(SharedComponentSamples.failedGoal.title)
        val hookFailed = boundsOf("Hook fehlgeschlagen")
        assertTrue("$hookFailed is under $title", hookFailed.top > title.bottom)
        assertEquals(PILL_PADDING, hookFailed.left - identifier.left)
        assertEquals(8.dp, title.left - identifier.right)
        assertEquals("Hook failed stays on one line", 1, textLayout("Hook fehlgeschlagen").lineCount)
    }

    @Test
    fun `a goal reads its waiting count, not its fraction or in-progress count, which the bar's state says`() {
        show { GoalSection(listOf(SharedComponentSamples.waitingGoal)) }
        compose.onAllNodes(hasText("4/9", substring = true), useUnmergedTree = true).assertCountEquals(0)
        compose.onNode(hasText("2 waiting on you")).assertExists()
        compose.onAllNodes(hasText("in progress", substring = true)).assertCountEquals(0)
        compose.onNode(hasState("4 of 9 done, 2 in review, 1 in progress")).assertExists()
    }

    @Test
    fun `a goal that opens nothing reads as one item`() {
        show { GoalSection(SharedComponentSamples.goals) }
        compose.onNode(hasText("G541") and hasText("Native mobile apps") and hasText("2 waiting on you")).assertExists()
    }

    @Test
    fun `a later goal's row is 16 dp, a 1 dp line and 14 dp after the goal before it`() {
        show { GoalSection(SharedComponentSamples.goals) }
        val before = boundsOf("2 waiting on you")
        val after = boundsOf(SharedComponentSamples.failedGoal.title)
        assertEquals(16.dp + 1.dp + 14.dp, after.top - before.bottom)
    }

    @Test
    fun `a goal's counts are ink-3 footnotes, each 5 dp after its 7 dp dot and 12 dp after the count before`() {
        show { GoalSection(listOf(SharedComponentSamples.waitingGoal)) }
        val (waiting, doing) =
            compose.onAllNodesWithTag(GOAL_COUNT_TAG, useUnmergedTree = true).fetchSemanticsNodes().map { node ->
                with(compose.density) { node.boundsInRoot.left.toDp() to node.boundsInRoot.right.toDp() }
            }
        assertEquals(7.dp + 5.dp, boundsOf("2 waiting on you").left - waiting.first)
        assertEquals(12.dp, doing.first - waiting.second)
        val style = textLayout("2 waiting on you").layoutInput.style
        assertEquals(StrideColors.Light.ink3, style.color)
        assertEquals(StrideTextStyles.footnote.fontSize, style.fontSize)
    }

    @Test
    fun `a goal's row with no bound on its width is as wide as its parts on one line`() {
        val title =
            runCatching {
                show {
                    Row(Modifier.horizontalScroll(rememberScrollState())) {
                        GoalSection(listOf(SharedComponentSamples.failedGoal))
                    }
                }
                textLayout(SharedComponentSamples.failedGoal.title)
            }.getOrElse { throw AssertionError("the unbounded row did not lay out", it) }
        assertEquals(1, title.lineCount)
        assertEquals(8.dp, boundsOf(SharedComponentSamples.failedGoal.title).left - boundsOf("G542").right)
    }

    @Test
    fun `a decision card's content is 15 dp in from its side and 13 dp up from its foot, border and padding`() {
        show {
            Box(Modifier.testTag(CARD)) { DecisionCard(SharedComponentSamples.readyEmpty) }
        }
        val card = compose.onNodeWithTag(CARD).getUnclippedBoundsInRoot()
        assertEquals(1.dp + 14.dp, boundsOf("G557").left - card.left)
        assertEquals(1.dp + 12.dp, card.bottom - boundsOf("Ready is empty").bottom)
    }

    @Test
    fun `a goal section's content is 15 dp in from its edges, its 1 dp border and its padding`() {
        show {
            Box(Modifier.testTag(CARD)) { GoalSection(listOf(SharedComponentSamples.waitingGoal)) }
        }
        val section = compose.onNodeWithTag(CARD).getUnclippedBoundsInRoot()
        assertEquals(1.dp + 14.dp, boundsOf("G541").left - section.left)
        assertEquals(1.dp + 14.dp, boundsOf("Native mobile apps").top - section.top)
    }

    @Test
    fun `a tappable card with nothing in it is still 48 dp tall`() {
        show {
            Box(Modifier.testTag(EMPTY_CARD)) {
                StrideCard(onClick = {}) {}
            }
        }
        compose.onNodeWithTag(EMPTY_CARD).assertHeightIsAtLeast(48.dp)
    }

    @Test
    fun `a count badge shows for a count and not for zero, and TalkBack reads none of it`() {
        show {
            Column {
                CountBadge(0)
                CountBadge(4)
            }
        }
        compose.onAllNodesWithTag(COUNT_BADGE_TAG, useUnmergedTree = true).assertCountEquals(1)
        compose.onAllNodes(hasText("4")).assertCountEquals(0)
    }

    @Test
    fun `a count badge of one digit is an 18 dp circle`() {
        show { CountBadge(4) }
        val badge = compose.onNodeWithTag(COUNT_BADGE_TAG, useUnmergedTree = true).getUnclippedBoundsInRoot()
        assertEquals(18.dp, badge.width)
        assertEquals(18.dp, badge.height)
    }

    @Test
    fun `a count badge of more digits widens and stays 18 dp tall`() {
        show { CountBadge(1_234) }
        val badge = compose.onNodeWithTag(COUNT_BADGE_TAG, useUnmergedTree = true).getUnclippedBoundsInRoot()
        assertTrue("wider than 18 dp: ${badge.width}", badge.width > 18.dp)
        assertEquals(18.dp, badge.height)
    }

    @Test
    fun `the static components take no taps but the buttons a card is given`() {
        show { BothGalleries() }
        val tappable = compose.onAllNodes(hasClickAction()).fetchSemanticsNodes().map { node ->
            node.config.getOrNull(SemanticsProperties.Text)?.joinToString()
        }
        assertEquals(listOf("Open review", "Open on the web"), tappable)
    }

    @Test
    fun `server text shows Markdown and links as plain text`() {
        show { CardsGallery() }
        val title = "Show the reviewer's verdicts on the Now card ${SharedComponentSamples.SERVER_TEXT}"
        assertPlain(compose.onNodeWithText(title, useUnmergedTree = true), title)
        val comment = "# ${SharedComponentSamples.SERVER_TEXT}"
        assertPlain(compose.onNodeWithText(comment, useUnmergedTree = true), comment)
    }

    @Test
    fun `a diff line longer than the screen wraps`() {
        show { DiffLines() }
        val text = SharedComponentSamples.added.spans.joinToString("") { it.text }
        assertTrue(textLayout(text).lineCount > 1)
    }

    @Test
    fun `a line number wider than the gutter widens it rather than being cut`() {
        val long = SharedComponentSamples.context.copy(newNumber = 123456)
        show {
            Column {
                DiffLine(SharedComponentSamples.context)
                DiffLine(long)
            }
        }
        val four = compose.onNodeWithContentDescription("Line 1203", useUnmergedTree = true).getUnclippedBoundsInRoot()
        val six = compose.onNodeWithContentDescription("Line 123456", useUnmergedTree = true).getUnclippedBoundsInRoot()
        assertTrue("$six is wider than $four", six.right - six.left > four.right - four.left)
    }

    @Test
    fun `a progress bar with blocked tasks reads them`() {
        show { StrideProgressBar(SharedComponentSamples.bars[2]) }
        compose.onNode(hasState("1 of 5 done, 1 in progress, 1 blocked")).assertExists()
    }

    @Test
    @Config(qualifiers = "de-w411dp-h1600dp-xhdpi")
    fun `a progress bar reads its counts in German`() {
        show { PillsGallery() }
        val reading = stateOf(compose.onNode(hasStateContaining("von 9")))
        assertTrue(reading, reading.startsWith("4 von 9 erledigt"))
        assertTrue(reading, reading.contains("1 in Prüfung"))
        assertTrue(reading, reading.contains("2 in Arbeit"))
        compose.onNode(hasState("Noch keine Aufgaben")).assertExists()
    }

    @Test
    fun `a progress bar joins its counts as a standard list before Android 13`() {
        ReflectionHelpers.setStaticField(Build.VERSION::class.java, "SDK_INT", Build.VERSION_CODES.S_V2)
        show { StrideProgressBar(SharedComponentSamples.bars[0]) }
        compose.onNode(hasState("4 of 9 done, 1 in review, and 2 in progress")).assertExists()
    }

    @Test
    fun `the offline banner says when its data was fetched`() {
        show { OfflineBanner(SharedComponentSamples.fetchedAt, timeZone = SharedComponentSamples.utc) }
        val text = compose.onNode(
            hasText("Offline", substring = true)
        ).fetchSemanticsNode().config[SemanticsProperties.Text]
        val sentence = text.joinToString("") { it.text }
        assertTrue(sentence, sentence.startsWith("Offline · showing what you had at "))
        assertTrue(sentence, sentence.contains("9:41"))
        compose.onAllNodesWithContentDescription("", substring = true).assertCountEquals(0)
    }

    @Test
    fun `an offline notice reads its text as one sentence with no icon label`() {
        show { OfflineNotice("Offline, and nothing is saved yet.", Modifier.testTag("notice")) }
        val text = compose.onNodeWithTag("notice").fetchSemanticsNode().config.getOrNull(SemanticsProperties.Text)
        assertEquals(listOf("Offline, and nothing is saved yet."), text?.map { it.text })
        compose.onAllNodesWithContentDescription("", substring = true).assertCountEquals(0)
    }

    @Test
    fun `an agent avatar reads the name`() {
        show { PillsGallery() }
        compose.onAllNodesWithContentDescription("Sam Rivera").assertCountEquals(AvatarSize.entries.size)
        compose.onAllNodesWithContentDescription("Claude Opus 5.5").assertCountEquals(AvatarSize.entries.size)
    }

    @Test
    fun `a decision card reads its agent's name once`() {
        show { DecisionCard(SharedComponentSamples.review) }
        compose.onAllNodes(hasText("Claude Opus 5.5")).assertCountEquals(1)
        compose.onAllNodesWithContentDescription("Claude Opus 5.5").assertCountEquals(0)
    }

    @Test
    fun `a decision card reads its age in words`() {
        show {
            Column {
                DecisionCard(SharedComponentSamples.review)
                DecisionCard(SharedComponentSamples.released)
                DecisionCard(SharedComponentSamples.readyEmpty.copy(waited = Duration.ofMinutes(-5)))
            }
        }
        compose.onNodeWithContentDescription("2 minutes").assertExists()
        compose.onNodeWithContentDescription("3 hours").assertExists()
        compose.onNodeWithContentDescription("0 minutes").assertExists()
        compose.onAllNodes(hasText("2m") or hasText("3h")).assertCountEquals(0)
    }

    @Test
    fun `the shared components' text reaches 4_5 to 1 on its background in light`() {
        assertEquals(emptyList<String>(), contrastFailures(StrideColors.Light))
    }

    @Test
    fun `the shared components' text reaches 4_5 to 1 on its background in dark`() {
        assertEquals(emptyList<String>(), contrastFailures(StrideColors.Dark))
    }

    @Test
    fun `a decision card lays its buttons in one row 8 dp apart and 4 dp under the issue`() {
        show {
            DecisionCard(SharedComponentSamples.review) {
                Text(FIRST_BUTTON)
                Text(SECOND_BUTTON)
            }
        }
        val first = compose.onNodeWithText(FIRST_BUTTON).getUnclippedBoundsInRoot()
        val second = compose.onNodeWithText(SECOND_BUTTON).getUnclippedBoundsInRoot()
        assertEquals(first.top, second.top)
        assertEquals(8.dp, second.left - first.right)
        val issue = compose.onNodeWithText("after_doing failed: 2 tests").getUnclippedBoundsInRoot()
        assertEquals(4.dp, first.top - issue.bottom - CARD_GAP)
    }

    private fun show(content: @Composable () -> Unit) {
        compose.setContent {
            StrideTheme(darkTheme = false) {
                Box(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) { content() }
            }
        }
    }

    @Composable
    private fun BothGalleries() {
        Column {
            PillsGallery()
            CardsGallery()
        }
    }

    @Composable
    private fun DiffLines() {
        Column {
            with(SharedComponentSamples) {
                for (line in listOf(hunk, context, removed, added, comment, modules)) DiffLine(line)
            }
        }
    }

    private fun boundsOf(text: String): DpRect =
        compose.onNodeWithText(text, useUnmergedTree = true).getUnclippedBoundsInRoot()

    private fun hasState(reading: String): SemanticsMatcher =
        SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, reading)

    private fun hasStateContaining(part: String): SemanticsMatcher =
        SemanticsMatcher("state description contains $part") { node ->
            node.config.getOrNull(SemanticsProperties.StateDescription)?.contains(part) == true
        }

    private fun stateOf(node: SemanticsNodeInteraction): String =
        node.fetchSemanticsNode().config[SemanticsProperties.StateDescription]

    private fun annotated(text: String): AnnotatedString = compose.onNodeWithText(
        text,
        useUnmergedTree = true
    ).fetchSemanticsNode().config[SemanticsProperties.Text].single()

    private fun spanColors(text: String): Map<String, Color> {
        val line = annotated(text)
        return line.spanStyles.associate { range -> line.text.substring(range.start, range.end) to range.item.color }
    }

    private fun assertPlain(node: SemanticsNodeInteraction, expected: String) {
        val text = node.fetchSemanticsNode().config[SemanticsProperties.Text].single()
        assertEquals(expected, text.text)
        assertEquals(emptyList<Any>(), text.getLinkAnnotations(0, text.length))
        val styled = text.spanStyles.filter {
            it.item.fontWeight != null || it.item.fontStyle != null ||
                it.item.fontFamily != null
        }
        assertEquals(emptyList<Any>(), styled)
        assertEquals(null, node.fetchSemanticsNode().config.getOrNull(SemanticsActions.OnClick))
    }

    private fun textLayout(text: String): TextLayoutResult {
        val layouts = mutableListOf<TextLayoutResult>()
        compose.onNodeWithText(text, useUnmergedTree = true).fetchSemanticsNode()
            .config[SemanticsActions.GetTextLayoutResult].action?.invoke(layouts)
        return layouts.single()
    }
}

/**
 * Every pair of text and background the shared components draw, derived from
 * their own enums so a new state is measured too, under the 4.5:1 text floor.
 */
private fun contrastFailures(colors: StrideColors): List<String> {
    val pairs =
        VerdictState.entries.map { "verdict $it" to (it.ink(colors) to it.fill(colors)) } +
            StatusTone.entries.map { "tone $it" to (it.ink(colors) to it.fill(colors)) } +
            AgentFamily.entries.map { "avatar $it" to (it.ink(colors) to it.fill(colors)) } +
            DiffLineKind.entries.flatMap { kind ->
                val background = kind.background(colors) ?: colors.surface
                listOf(
                    "diff $kind number" to (kind.numberInk(colors) to background),
                    "diff $kind text" to (kind.textInk(colors) to background)
                ) +
                    HighlightClass.entries.map { span ->
                        "diff $kind $span" to ((span.ink(colors) ?: kind.textInk(colors)) to background)
                    }
            } +
            listOf(
                "offline banner" to (colors.ink to colors.stDoingSoft),
                "count badge" to (StrideColors.Light.ink to colors.strideOrange),
                "decision issue" to (colors.stBlocked to colors.surface),
                "decision kind, identifier and age, goal identifier, fraction rest and counts" to
                    (colors.ink3 to colors.surface)
            )
    return pairs.filter { (_, pair) -> contrast(pair.first, pair.second) < TEXT_FLOOR }
        .map { (name, pair) -> "$name is ${contrast(pair.first, pair.second)}:1" }
}

private fun contrast(first: Color, second: Color): Double {
    val lighter = maxOf(first.luminance(), second.luminance())
    val darker = minOf(first.luminance(), second.luminance())
    return (lighter + LUMINANCE_OFFSET) / (darker + LUMINANCE_OFFSET)
}

/** The space a card's column leaves between its rows. */
private val CARD_GAP = 8.dp

/** A pill's text sits this far inside its start edge. */
private val PILL_PADDING = 7.dp
private const val FIRST_BUTTON = "First"
private const val SECOND_BUTTON = "Second"
private const val EMPTY_CARD = "empty card"
private const val CARD = "card"
private const val TEXT_FLOOR = 4.5
private const val LUMINANCE_OFFSET = 0.05
