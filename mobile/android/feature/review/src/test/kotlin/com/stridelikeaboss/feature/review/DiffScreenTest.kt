package com.stridelikeaboss.feature.review

import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.data.ReviewFileNote
import com.stridelikeaboss.core.designsystem.StrideTheme
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** What TalkBack reads of a file, the buttons that page with no swipe, and how the bar lays them out. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h2000dp-xxhdpi")
class DiffScreenTest {
    @get:Rule
    val compose = createComposeRule()

    private val pressed = mutableListOf<String>()

    @Before
    fun checks() {
        compose.enableAccessibilityChecks()
    }

    @Test
    fun `TalkBack reads added and removed lines`() {
        show(FILE)

        compose.onNode(hasContentDescription("Added, line 11")).assertExists()
        compose.onNode(hasContentDescription("Removed, line 11")).assertExists()
        compose.onNode(hasContentDescription("Line 10")).assertExists()
    }

    @Test
    fun `the counts read in words and the code box is named for the file`() {
        show(FILE)

        compose.onNode(hasContentDescription("9 lines added")).assertExists()
        compose.onNode(hasContentDescription("3 lines removed")).assertExists()
        compose.onNode(hasContentDescription("Diff of admin.html.heex")).assertExists()
        compose.onNodeWithText("1 of 6").assertExists()
    }

    @Test
    fun `notes show their reviewer and the note's text as sent`() {
        val link = "See [the docs](https://example.test) and <b>this</b>"
        val note =
            ReviewFileNote(line = 12, anchored = true, severity = "minor", category = "security", description = link)
        show(SHOWN.copy(pages = mapOf(2 to DiffPage(DiffContent(Diffs.heex.copy(notes = listOf(note))), NOW))))

        val inline = compose.onNodeWithTag(DiffTags.INLINE_NOTE).fetchSemanticsNode()
        val text = inline.config.getOrNull(SemanticsProperties.Text).orEmpty().joinToString { shown -> shown.text }
        assertEquals("Security reviewer: $link", text)
        val annotations = inline.config.getOrNull(SemanticsProperties.Text).orEmpty()
            .flatMap { shown -> shown.getLinkAnnotations(0, shown.length) }
        assertTrue(annotations.isEmpty())
    }

    @Test
    fun `a whole-file note shows above the code`() {
        show(FILE)

        val note = compose.onNodeWithTag(DiffTags.FILE_NOTE).fetchSemanticsNode().boundsInRoot
        val code = compose.onAllNodesWithTag(DiffTags.CODE).fetchSemanticsNodes().first().boundsInRoot
        assertTrue(note.bottom <= code.top)
    }

    @Test
    fun `Next file and Previous file page with no swipe`() {
        show(FILE)

        compose.onNodeWithTag(DiffTags.NEXT).performClick()
        compose.onNodeWithTag(DiffTags.PREVIOUS).performClick()
        compose.onNodeWithTag(DiffTags.BACK).performClick()

        assertEquals(listOf("next", "previous", "back"), pressed)
    }

    @Test
    fun `TalkBack's Next file action on the pager pages with no swipe`() {
        show(FILE)

        val pager = compose.onNodeWithTag(DiffTags.PAGER).fetchSemanticsNode()
        val actions = pager.config[SemanticsActions.CustomActions]
        assertEquals(listOf("Next file", "Previous file"), actions.map { action -> action.label })
        actions.first().action()

        assertEquals(listOf("next"), pressed)
    }

    @Test
    fun `one file disables Previous and Next`() {
        show(ONE_FILE)

        compose.onNodeWithTag(DiffTags.NEXT).assertIsNotEnabled()
        compose.onNodeWithTag(DiffTags.PREVIOUS).assertIsNotEnabled()
        compose.onNodeWithTag(DiffTags.BACK).assertIsEnabled()
        val pager = compose.onNodeWithTag(DiffTags.PAGER).fetchSemanticsNode()
        assertTrue(pager.config.getOrNull(SemanticsActions.CustomActions).orEmpty().isEmpty())
    }

    @Test
    fun `the buttons sit side by side at 411 dp`() {
        show(FILE)

        val back = compose.onNodeWithTag(DiffTags.BACK).fetchSemanticsNode().boundsInRoot
        val next = compose.onNodeWithTag(DiffTags.NEXT).fetchSemanticsNode().boundsInRoot
        assertEquals(back.top, next.top)
        compose.onNode(hasContentDescription("Previous file")).assertExists()
    }

    @Test
    @Config(qualifiers = "w390dp-h2000dp-xxhdpi")
    fun `the buttons sit side by side on a 390 dp phone`() {
        show(FILE)

        val back = compose.onNodeWithTag(DiffTags.BACK).fetchSemanticsNode().boundsInRoot
        val next = compose.onNodeWithTag(DiffTags.NEXT).fetchSemanticsNode().boundsInRoot
        assertEquals(back.top, next.top)
    }

    @Test
    @Config(qualifiers = "w360dp-h2000dp-xxhdpi")
    fun `the buttons stack under 375 dp and Previous says its name`() {
        show(FILE)

        assertStacked()
    }

    @Test
    fun `the buttons stack at 200 percent text`() {
        RuntimeEnvironment.setFontScale(2f)
        show(FILE)

        assertStacked()
    }

    @Test
    fun `a binary file says there is no diff to show`() {
        show(ONE_FILE)

        compose.onNodeWithTag(DiffTags.EMPTY).assertExists()
        assertEquals(0, compose.onAllNodesWithTag(DiffTags.LINE).fetchSemanticsNodes().size)
    }

    @Test
    fun `a capped file says only its first lines show`() {
        show(SHOWN.copy(pages = mapOf(2 to DiffPage(DiffContent(Diffs.heex.copy(truncated = true)), NOW))))

        compose.onNodeWithTag(DiffTags.CAPPED, useUnmergedTree = true).assertExists()
    }

    @Test
    fun `a gone file says so`() {
        show(SHOWN.copy(pages = mapOf(2 to DiffPage(gone = true))))

        compose.onNodeWithTag(DiffTags.GONE).assertExists()
    }

    private fun assertStacked() {
        val back = compose.onNodeWithTag(DiffTags.BACK).fetchSemanticsNode().boundsInRoot
        val previous = compose.onNodeWithTag(DiffTags.PREVIOUS).fetchSemanticsNode().boundsInRoot
        val next = compose.onNodeWithTag(DiffTags.NEXT).fetchSemanticsNode().boundsInRoot
        assertTrue(back.bottom <= previous.top)
        assertTrue(previous.bottom <= next.top)
        compose.onNode(hasText("Previous file")).assertExists()
    }

    private fun show(state: DiffUiState) {
        val actions = DiffActions(
            onBack = { pressed += "back" },
            onNext = { pressed += "next" },
            onPrevious = { pressed += "previous" },
            onShowPage = {}
        )
        compose.setContent {
            StrideTheme {
                DiffScreen(state = state, actions = actions, timeZone = TimeZone.getTimeZone("UTC"))
            }
        }
    }

    private companion object {
        val SHOWN = DiffUiState(
            taskId = Reviews.TASK_ID,
            files = Reviews.seatCount.files.sortedBy { file -> !file.flagged },
            filesVersion = Reviews.FILES_VERSION
        )
        val FILE = SHOWN.copy(pages = mapOf(Diffs.heex.index to DiffPage(DiffContent(Diffs.heex), NOW)))
        val ONE_FILE = DiffUiState(
            taskId = Reviews.TASK_ID,
            files = listOf(Reviews.file(0, "priv/static/images/seats.png", null, null, flagged = false)),
            filesVersion = Reviews.FILES_VERSION,
            pages = mapOf(0 to DiffPage(DiffContent(Diffs.of(0).copy(lines = emptyList())), NOW))
        )
    }
}
