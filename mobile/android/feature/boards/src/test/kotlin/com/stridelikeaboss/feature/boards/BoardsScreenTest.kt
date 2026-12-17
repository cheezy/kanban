package com.stridelikeaboss.feature.boards

import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.assertWidthIsAtLeast
import androidx.compose.ui.test.getBoundsInRoot
import androidx.compose.ui.test.hasAnyDescendant
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isSelectable
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.data.BoardColumn
import com.stridelikeaboss.core.data.PromoteResult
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

/** What the Boards screen shows for each state, and what its picker, chips, cards and buttons send. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h1400dp-xxhdpi")
class BoardsScreenTest {
    @get:Rule
    val compose = createComposeRule()

    private val sent = mutableListOf<String>()
    private val actions = BoardsActions(
        choose = { id -> sent += "choose $id" },
        select = { column -> sent += "select $column" },
        openMenu = { sent += "openMenu" },
        closeMenu = { sent += "closeMenu" },
        closeGone = { sent += "closeGone" },
        toggle = { id -> sent += "toggle $id" },
        toggleGoal = { id -> sent += "toggleGoal $id" },
        open = { id -> sent += "open $id" },
        showMore = { sent += "showMore" },
        setReview = { on -> sent += "setReview $on" },
        clear = { sent += "clear" },
        move = { sent += "move" },
        closeNotice = { sent += "closeNotice" }
    )

    @Before
    fun checks() {
        compose.enableAccessibilityChecks()
    }

    @Test
    fun `the picker names the board and its status and opens the menu`() {
        show(Boards.state())

        compose.onNodeWithText("Web app").assertExists()
        compose.onNodeWithText("2 agents idle · 3 tasks in Ready").assertExists()
        compose.onNodeWithTag(BoardsTags.PICKER).assert(
            SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Button)
        ).performClick()

        assertEquals(listOf("openMenu"), sent)
    }

    @Test
    fun `the menu groups boards under headings and ticks the chosen one`() {
        show(Boards.state().copy(menuOpen = true))

        compose.onNodeWithText("Platform").assert(SemanticsMatcher.keyIsDefined(SemanticsProperties.Heading))
        compose.onNodeWithText("Shared with you").assert(SemanticsMatcher.keyIsDefined(SemanticsProperties.Heading))
        compose.onAllNodesWithTag(BoardsTags.MENU_ROW).assertCountEquals(4)
        compose.onNode(hasText("Web app") and isSelectable(), useUnmergedTree = false).assertIsSelected()
        compose.onNodeWithText("Partner roadmap").performClick()

        assertEquals(listOf("choose ${Boards.shared.id}"), sent)
    }

    @Test
    fun `column chips are tabs with their counts`() {
        show(Boards.state())

        compose.onAllNodesWithTag(BoardsTags.CHIP).assertCountEquals(5)
        compose.onAllNodesWithTag(BoardsTags.CHIP).onFirst().assertIsSelected()
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab))
            .assert(hasText("Backlog") and hasText("14"))
        compose.onNode(hasText("Ready") and hasText("3")).performClick()

        assertEquals(listOf("select ${BoardColumn.READY}"), sent)
    }

    @Test
    fun `Done shows no count and says it is read-only`() {
        show(Boards.state(page = Boards.page(column = BoardColumn.DONE)))

        compose.onNodeWithTag(BoardsTags.DONE_LINE).assert(hasText("Done is read-only."))
        compose.onNode(hasText("Done") and isSelectable()).assert(
            SemanticsMatcher("one text") { node ->
                node.config.getOrElse(SemanticsProperties.Text) { emptyList() }.map { text -> text.text } ==
                    listOf("Done")
            }
        )
        compose.onAllNodesWithTag(BoardsTags.CHECK).assertCountEquals(0)
    }

    @Test
    fun `a read-only board shows the Read-only pill and no checks`() {
        show(Boards.state(page = Boards.page(board = Boards.shared)))

        compose.onNodeWithTag(BoardsTags.PICKER).assert(hasText("Read-only"))
        compose.onNodeWithTag(BoardsTags.READ_ONLY, useUnmergedTree = true).assertExists()
        compose.onAllNodesWithTag(BoardsTags.CHECK).assertCountEquals(0)
    }

    @Test
    fun `a board the person may change has no Read-only pill`() {
        show(Boards.state())

        compose.onAllNodesWithTag(BoardsTags.READ_ONLY, useUnmergedTree = true).assertCountEquals(0)
        compose.onNodeWithTag(BoardsTags.PICKER).assert(hasText("Read-only").not())
    }

    @Test
    fun `an empty column says Nothing in it`() {
        show(Boards.state(page = Boards.page(cards = emptyList())))

        compose.onNodeWithTag(BoardsTags.COLUMN_EMPTY).assert(hasText("Nothing in Backlog."))
        compose.onAllNodesWithTag(BoardsTags.SHOW_MORE).assertCountEquals(0)
    }

    @Test
    fun `a card reads its identifier, title and counts and opens its task`() {
        show(Boards.state())

        compose.onNodeWithText("W2719").assertExists()
        compose.onNodeWithText("0 criteria").assertExists()
        compose.onNodeWithText("0 key files").assertExists()
        compose.onNodeWithText("Ask legal about the export retention period").performClick()

        assertEquals(listOf("open ${Boards.captured.id}"), sent)
    }

    @Test
    fun `a Backlog card's check is a 48 dp checkbox named for the card`() {
        show(Boards.state(picked = setOf(Boards.export.id)))

        compose.onNodeWithContentDescription("Select W2701").assertIsOn()
            .assertWidthIsAtLeast(48.dp)
            .assertHeightIsAtLeast(48.dp)
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Checkbox))
        compose.onNodeWithContentDescription("Select W2719").assertIsOff().performClick()

        assertEquals(listOf("toggle ${Boards.captured.id}"), sent)
    }

    @Test
    fun `Show more asks for the next page`() {
        show(Boards.state(page = Boards.page(cards = Boards.cards(100), total = 150, nextPage = 2)))

        compose.onNodeWithTag(BoardsTags.LIST).performScrollToNode(hasText("Show more"))
        compose.onNodeWithTag(BoardsTags.SHOW_MORE).assertIsEnabled().performClick()

        assertEquals(listOf("showMore"), sent)
    }

    @Test
    fun `Show more waits while the next page loads`() {
        val state = Boards.state(page = Boards.page(cards = Boards.cards(2), total = 150, nextPage = 2))
        show(state.copy(loadingMore = true))

        compose.onNodeWithTag(BoardsTags.SHOW_MORE).assertIsNotEnabled()
    }

    @Test
    fun `exactly 100 cards offer no Show more`() {
        show(Boards.state(page = Boards.page(cards = Boards.cards(100), total = 100)))

        compose.onNodeWithTag(BoardsTags.LIST).performScrollToNode(hasText("W100"))
        compose.onAllNodesWithTag(BoardsTags.SHOW_MORE).assertCountEquals(0)
    }

    @Test
    fun `a gone board shows a notice that closes`() {
        show(Boards.state(page = null, boardId = Boards.api.id, boardGone = true))

        compose.onNodeWithText("That board is no longer shared with you.").assertExists()
        compose.onNodeWithTag(BoardsTags.GONE).assertExists()
        compose.onNode(hasContentDescription("Close") or hasContentDescription("Dismiss")).performClick()

        assertEquals(listOf("closeGone"), sent)
    }

    @Test
    fun `offline shows when the copy was fetched`() {
        show(Boards.state(online = false))

        compose.onAllNodesWithText("10:05", substring = true).assertCountEquals(1)
    }

    @Test
    fun `offline with nothing saved says so`() {
        show(BoardsUiState(online = false))

        compose.onNodeWithTag(BoardsTags.NOTHING_SAVED).assertExists()
        compose.onAllNodesWithTag(BoardsTags.PICKER).assertCountEquals(0)
    }

    @Test
    fun `no boards shows the empty state`() {
        show(Boards.state(page = null, boards = emptyList()))

        compose.onNodeWithTag(BoardsTags.EMPTY).assert(
            hasText("No boards yet. Boards shared with you on the web show here.")
        )
        compose.onAllNodesWithTag(BoardsTags.CHIPS).assertCountEquals(0)
    }

    @Test
    fun `loading reads as loading boards`() {
        show(BoardsUiState())

        compose.onNodeWithContentDescription("Loading boards").assertExists()
    }

    @Test
    fun `a column loading reads as loading cards`() {
        show(Boards.state(page = null))

        compose.onNodeWithContentDescription("Loading cards").assertExists()
    }

    @Test
    fun `the promote bar sends the switch, Clear and Move`() {
        show(Boards.state(picked = setOf(Boards.export.id, Boards.captured.id)))

        compose.onNodeWithTag(BoardsTags.PROMOTE_REVIEW)
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Switch))
            .assertIsOff()
            .performClick()
        compose.onNodeWithTag(BoardsTags.PROMOTE_CLEAR).assert(hasText("Clear")).performClick()
        compose.onNodeWithTag(
            BoardsTags.PROMOTE_MOVE
        ).assert(hasText("Move 2 to Ready")).assertIsEnabled().performClick()

        assertEquals(listOf("setReview true", "clear", "move"), sent)
        compose.onAllNodesWithTag(BoardsTags.PROMOTE_OFFLINE).assertCountEquals(0)
    }

    @Test
    fun `the switch reads its label and its state`() {
        show(Boards.state(picked = setOf(Boards.export.id), needsReview = true))

        compose.onNodeWithTag(BoardsTags.PROMOTE_REVIEW)
            .assert(hasText("Review them before Done"))
            .assert(hasText("Sets needs_review on the selected tasks"))
            .assertIsOn()
            .performClick()

        assertEquals(listOf("setReview false"), sent)
    }

    @Test
    fun `nothing picked shows no promote bar`() {
        show(Boards.state())

        compose.onAllNodesWithTag(BoardsTags.PROMOTE_BAR).assertCountEquals(0)
    }

    @Test
    fun `offline disables Move and says why`() {
        show(Boards.state(picked = setOf(Boards.export.id), online = false))

        compose.onNodeWithTag(BoardsTags.PROMOTE_MOVE).assertIsNotEnabled()
        compose.onNodeWithTag(BoardsTags.PROMOTE_CLEAR).assertIsEnabled()
        compose.onNodeWithTag(BoardsTags.PROMOTE_OFFLINE).assert(hasText("Moving tasks to Ready needs a connection."))
        compose.onAllNodesWithTag(BoardsTags.CHECK).onFirst().assertIsEnabled()
    }

    @Test
    fun `a move being sent disables the switch and Clear and Move`() {
        show(Boards.state(picked = setOf(Boards.export.id)).copy(promoting = true))

        compose.onNodeWithTag(BoardsTags.PROMOTE_REVIEW).assertIsNotEnabled()
        compose.onNodeWithTag(BoardsTags.PROMOTE_MOVE).assertIsNotEnabled()
        compose.onNodeWithTag(BoardsTags.PROMOTE_CLEAR).assertIsNotEnabled()
    }

    @Test
    fun `the bar's buttons are 48 dp tall`() {
        show(Boards.state(picked = setOf(Boards.export.id)))

        compose.onNodeWithTag(BoardsTags.PROMOTE_MOVE).assertHeightIsAtLeast(48.dp)
        compose.onNodeWithTag(BoardsTags.PROMOTE_CLEAR).assertHeightIsAtLeast(48.dp)
    }

    @Test
    fun `the heading over Backlog cards is a heading`() {
        show(Boards.state())

        compose.onNodeWithTag(BoardsTags.HEADING)
            .assert(hasText("CHOOSE WHAT AGENTS CAN PICK UP"))
            .assert(SemanticsMatcher.keyIsDefined(SemanticsProperties.Heading))
    }

    @Test
    fun `a moved notice says the counts and closes`() {
        show(Boards.state(notice = PromoteNotice.of(PromoteResult.Moved(2, 1))))

        compose.onNodeWithTag(BoardsTags.NOTICE)
            .assert(hasAnyDescendant(hasText("Moved 2 tasks to Ready. 1 was already in Ready.")))
        compose.onNodeWithContentDescription("Close").performClick()

        assertEquals(listOf("closeNotice"), sent)
    }

    @Test
    fun `a refusal notice says why nothing moved`() {
        show(
            Boards.state(
                picked = setOf(Boards.export.id),
                notice = PromoteNotice.of(PromoteResult.NotPromotable(1))
            )
        )

        compose.onNodeWithTag(BoardsTags.NOTICE)
            .assert(hasAnyDescendant(hasText("1 selected task can't move to Ready any more, so nothing moved.")))
        compose.onNodeWithTag(BoardsTags.PROMOTE_BAR).assertExists()
    }

    @Test
    fun `a goal card sits above its indented tasks`() {
        show(Boards.state(page = Boards.goalsPage()))

        val goal = compose.onNodeWithContentDescription(SEATS_READING).getBoundsInRoot()
        val first = compose.onNode(hasTestTag(BoardsTags.CARD) and hasText("W2715")).getBoundsInRoot()
        val second = compose.onNode(hasTestTag(BoardsTags.CARD) and hasText("W2716")).getBoundsInRoot()
        val loose = compose.onNode(hasTestTag(BoardsTags.CARD) and hasText("W2701")).getBoundsInRoot()

        assertTrue(loose.bottom < goal.top)
        assertTrue(goal.bottom < first.top && first.bottom < second.top)
        assertEquals(loose.left + 16.dp, first.left)
        assertEquals(loose.left + 16.dp, second.left)
        assertEquals(loose.left + 34.dp, goal.left)
        assertEquals(loose.right, first.right)
        assertTrue(goal.bottom - goal.top < first.bottom - first.top)
    }

    @Test
    fun `a goal card outside Backlog starts at the cards' edge with no check`() {
        show(Boards.state(page = Boards.goalsPage().copy(column = BoardColumn.READY)))

        val goal = compose.onNodeWithContentDescription(SEATS_READING).getBoundsInRoot()
        val loose = compose.onNode(hasTestTag(BoardsTags.CARD) and hasText("W2701")).getBoundsInRoot()
        assertEquals(loose.left, goal.left)
        compose.onAllNodesWithTag(BoardsTags.GOAL_CHECK).assertCountEquals(0)
    }

    @Test
    fun `no goal check on a read-only board`() {
        show(Boards.state(page = Boards.goalsPage().copy(boardId = Boards.shared.id)))

        compose.onAllNodesWithTag(BoardsTags.GOAL_CHECK).assertCountEquals(0)
    }

    @Test
    fun `the goal's check names the goal and says what it moves`() {
        show(Boards.state(page = Boards.goalsPage()))

        compose.onAllNodesWithTag(BoardsTags.GOAL_CHECK).assertCountEquals(2)
        compose.onNodeWithContentDescription("Select G512")
            .assertIsOff()
            .assertIsEnabled()
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Checkbox))
            .assert(hasClickLabel("Moves all of this goal's Backlog tasks to Ready."))
            .assertWidthIsAtLeast(48.dp)
            .assertHeightIsAtLeast(48.dp)
            .performClick()
        assertEquals(listOf("toggleGoal ${Boards.seats.id}"), sent)
    }

    @Test
    fun `a picked goal holds its tasks on and says so`() {
        show(Boards.state(page = Boards.goalsPage(), picked = setOf(2701), pickedGoals = setOf(Boards.seats.id)))

        compose.onNodeWithContentDescription("Select G512").assertIsOn()
        compose.onNodeWithContentDescription("Select W2715")
            .assertIsOn()
            .assertIsNotEnabled()
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "Picked with its goal"))
        compose.onNodeWithContentDescription("Select W2720")
            .assertIsOff()
            .assert(SemanticsMatcher.keyNotDefined(SemanticsProperties.StateDescription))
        compose.onNodeWithText("Move 2 to Ready").assertExists()
    }

    @Test
    @Config(qualifiers = "de-w411dp-h2000dp-xxhdpi")
    fun `German at the largest text reads the goal's check and its held tasks`() {
        RuntimeEnvironment.setFontScale(2f)
        show(Boards.state(page = Boards.goalsPage(), pickedGoals = setOf(Boards.seats.id)))

        compose.onNodeWithContentDescription("G512 auswählen")
            .assertIsOn()
            .assert(hasClickLabel("Verschiebt alle Backlog-Aufgaben dieses Ziels nach Bereit."))
        compose.onNodeWithContentDescription("W2716 auswählen")
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "Mit ihrem Ziel ausgewählt"))
    }

    private fun hasClickLabel(label: String): SemanticsMatcher = SemanticsMatcher("click label $label") { node ->
        node.config.getOrNull(SemanticsActions.OnClick)?.label == label
    }

    @Test
    fun `TalkBack reads the goal card as one element`() {
        show(Boards.state(page = Boards.goalsPage()))

        compose.onAllNodesWithTag(BoardsTags.GOAL_CARD).assertCountEquals(2)
        compose.onNodeWithContentDescription(SEATS_READING)
            .assert(SemanticsMatcher.keyNotDefined(SemanticsProperties.Heading))
            .assert(SemanticsMatcher.keyNotDefined(SemanticsActions.OnClick))
        compose.onAllNodes(hasText("Seat management for organizations")).assertCountEquals(0)
        compose.onAllNodes(hasText("1/4")).assertCountEquals(0)
        compose.onAllNodes(hasText("GOAL")).assertCountEquals(0)
        compose.onNodeWithText("Card 2715").assertExists()
    }

    private fun show(state: BoardsUiState) {
        compose.setContent {
            StrideTheme(darkTheme = false) {
                BoardsScreen(state = state, actions = actions, timeZone = UTC)
            }
        }
    }

    private companion object {
        val UTC: TimeZone = TimeZone.getTimeZone("UTC")
        const val SEATS_READING = "Goal G512, Seat management for organizations, 1 of 4 done"
    }
}
