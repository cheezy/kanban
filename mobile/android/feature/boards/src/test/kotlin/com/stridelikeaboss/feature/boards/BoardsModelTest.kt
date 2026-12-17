package com.stridelikeaboss.feature.boards

import com.stridelikeaboss.core.data.BoardColumn
import com.stridelikeaboss.core.data.BoardGroup
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.Priority
import java.text.Collator
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The Boards screen's models: the picker's groups, the kept totals, the picker and card text. */
class BoardsModelTest {
    private val english = Collator.getInstance(Locale.ENGLISH)

    @Test
    fun `workspaces sort by name in the reader's language`() {
        val zeta = Boards.web.copy(id = 40, group = BoardGroup.Workspace(9, "zeta"))
        val alpha = Boards.web.copy(id = 41, group = BoardGroup.Workspace(8, "Älpha"))

        val groups = BoardSections.of(listOf(zeta, Boards.web, alpha), english).map { section -> section.group }

        assertEquals(listOf(alpha.group, Boards.web.group, zeta.group), groups)
    }

    @Test
    fun `boards with one name sort by id and empty groups are left out`() {
        val twin = Boards.web.copy(id = 5)

        val sections = BoardSections.of(listOf(Boards.web, twin), english)

        assertEquals(listOf(5, Boards.web.id), sections.single().boards.map { board -> board.id })
    }

    @Test
    fun `initials take the first letter of two words`() {
        assertEquals("WA", BoardSections.initials("  web   app  "))
    }

    @Test
    fun `initials of one word take its first two letters`() {
        assertEquals("AP", BoardSections.initials("API"))
    }

    @Test
    fun `initials keep a letter outside the basic plane whole`() {
        assertEquals("𝔸B", BoardSections.initials("𝔸lpha beta"))
    }

    @Test
    fun `initials of a blank name are empty`() {
        assertEquals("", BoardSections.initials("   "))
    }

    @Test
    fun `a page total keeps its count until a newer list shows`() {
        val totals = BoardColumnTotals()
        totals.showList(1)
        totals.record(15, BoardColumn.BACKLOG, 12, 2)
        assertEquals(15, totals.total(12, BoardColumn.BACKLOG))

        totals.showList(3)
        assertNull(totals.total(12, BoardColumn.BACKLOG))
    }

    @Test
    fun `an older list leaves a newer page total`() {
        val totals = BoardColumnTotals()
        totals.record(15, BoardColumn.BACKLOG, 12, 4)
        totals.showList(3)

        assertEquals(15, totals.total(12, BoardColumn.BACKLOG))
    }

    @Test
    fun `a page asked for before the list showed is refused`() {
        val totals = BoardColumnTotals()
        totals.showList(5)
        totals.record(15, BoardColumn.BACKLOG, 12, 4)

        assertNull(totals.total(12, BoardColumn.BACKLOG))
    }

    @Test
    fun `an older page never replaces a newer total`() {
        val totals = BoardColumnTotals()
        totals.record(15, BoardColumn.BACKLOG, 12, 6)
        totals.record(9, BoardColumn.BACKLOG, 12, 5)

        assertEquals(15, totals.total(12, BoardColumn.BACKLOG))
    }

    @Test
    fun `clear forgets the totals and the list`() {
        val totals = BoardColumnTotals()
        totals.showList(9)
        totals.record(15, BoardColumn.BACKLOG, 12, 10)
        totals.clear()
        totals.record(7, BoardColumn.READY, 12, 1)

        assertNull(totals.total(12, BoardColumn.BACKLOG))
        assertEquals(7, totals.total(12, BoardColumn.READY))
    }

    @Test
    fun `the picker reads idle agents and Ready tasks`() {
        val picker = BoardPickerContent.of(Boards.web)

        assertEquals("WA", picker.initials)
        assertEquals(
            BoardsText(
                DesignR.string.boards_status,
                listOf(
                    BoardsText.plural(DesignR.plurals.boards_idle_agents, 2),
                    BoardsText.plural(DesignR.plurals.boards_ready_count, 3)
                )
            ),
            picker.status
        )
    }

    @Test
    fun `a board with nothing Ready says so`() {
        val status = BoardPickerContent.of(Boards.api).status

        assertEquals(BoardsText(DesignR.string.boards_ready_empty), status.args[1])
    }

    @Test
    fun `the menu ticks the board that shows`() {
        val group = BoardMenuGroup.of(BoardSection(BoardGroup.Shared, listOf(Boards.shared)), Boards.shared.id)

        assertEquals(BoardsText(DesignR.string.boards_group_shared), group.heading)
        assertTrue(group.rows.single().chosen)
    }

    @Test
    fun `a card reads its counts, priority and label`() {
        val card = BoardCardContent.of(Boards.export, checkable = true, picked = true)

        assertEquals(Priority.fromApi("high"), card.priority)
        assertEquals("Frontend", card.labelName)
        assertEquals(BoardsText.plural(DesignR.plurals.boards_card_security, 1), card.counts[2])
        assertEquals(BoardsText(DesignR.string.boards_promote_select, listOf("W2701")), card.checkLabel)
        assertTrue(card.picked)
    }

    @Test
    fun `a card with no check is never picked`() {
        assertFalse(BoardCardContent.of(Boards.export, checkable = false, picked = true).picked)
    }

    @Test
    fun `a chip stacks its count from extra-large text`() {
        assertFalse(ChipLayout.stacks(1.3f))
        assertTrue(ChipLayout.stacks(1.5f))
    }

    @Test
    fun `a goal card stacks its done of total only at the largest font scale`() {
        assertFalse(GoalCardLayout.stacks(1.5f))
        assertTrue(GoalCardLayout.stacks(2f))
    }

    @Test
    fun `a card keeps its goal's id`() {
        assertEquals(900, BoardCardContent.of(Boards.export, checkable = false, picked = false).parentId)
        assertNull(BoardCardContent.of(Boards.captured, checkable = false, picked = false).parentId)
    }

    @Test
    fun `a chip count uses the reader's digits`() {
        assertEquals("1,280", ChipLayout.count(1280, Locale.ENGLISH))
        assertEquals("1.280", ChipLayout.count(1280, Locale.GERMAN))
    }
}
