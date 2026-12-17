package com.stridelikeaboss.feature.capture

import androidx.lifecycle.SavedStateHandle
import com.stridelikeaboss.core.data.Board
import com.stridelikeaboss.core.data.CaptureKind
import com.stridelikeaboss.core.data.CaptureLoad
import com.stridelikeaboss.core.data.CaptureResult
import com.stridelikeaboss.core.designsystem.R as DesignR
import dagger.Lazy
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** The New task sheet's view model over a fake source. */
class CaptureViewModelTest {
    // One scheduler for Main and the test body, so runTest drives the view model's scope.
    private val main = StandardTestDispatcher()
    private val source = FakeCaptureSource()
    private val handle = SavedStateHandle()
    private val viewModel = CaptureViewModel(Lazy { source }, handle)

    private val state: CaptureUiState get() = viewModel.uiState.value

    @Before
    fun setMain() {
        Dispatchers.setMain(main)
    }

    @After
    fun resetMain() {
        Dispatchers.resetMain()
    }

    @Test
    fun `saves to the board's Backlog`() = runTest(main) {
        opened()
        viewModel.choose(Captures.web.id)
        viewModel.choose(CaptureKind.DEFECT)
        viewModel.typeTitle("Sync does nothing offline")
        viewModel.typeAbout("No message shows.")
        viewModel.save()
        runCurrent()

        val save = source.saves.single()
        assertEquals(
            listOf(Captures.web.id, CaptureKind.DEFECT, "Sync does nothing offline", "No message shows."),
            listOf(save.boardId, save.kind, save.title, save.description)
        )
        assertTrue(state.saving)
        save.result.complete(CaptureResult.Saved)
        runCurrent()

        assertEquals(CaptureNotice.saved("Web app"), state.notice)
        assertEquals(CaptureText(DesignR.string.capture_saved, listOf("Web app")), state.notice?.text)
        assertFalse(state.saving)
    }

    @Test
    fun `Save is disabled without a title`() = runTest(main) {
        opened()
        viewModel.typeTitle("   ")
        viewModel.save()
        runCurrent()

        assertFalse(state.canSave)
        assertEquals(0, source.saves.size)
        viewModel.typeTitle("A title")
        assertTrue(state.canSave)
    }

    @Test
    fun `a 422 shows the field error`() = runTest(main) {
        saving("A title")
        source.saves.single().result.complete(CaptureResult.TitleRefused("should be at most 255 character(s)"))
        runCurrent()

        assertEquals("should be at most 255 character(s)", state.titleError)
        assertEquals("A title", state.title)
        assertNull(state.notice)
        viewModel.typeTitle("A shorter title")
        assertNull(state.titleError)
    }

    @Test
    fun `remembers the last board`() = runTest(main) {
        opened()

        assertEquals(Captures.personal.id, state.boardId)
        assertEquals(CaptureText.verbatim("Side projects"), state.boardValue)
    }

    @Test
    fun `a remembered board no longer offered falls back to the menu's first board`() = runTest(main) {
        source.last = Captures.shared.id
        opened(boards = listOf(Captures.personal, Captures.web, Captures.api))

        assertEquals(Captures.api.id, state.boardId)
    }

    @Test
    fun `a save clears the fields and Cancel reads Close`() = runTest(main) {
        assertEquals(DesignR.string.capture_cancel, CaptureUiState().dismissLabel)
        saving("A title", about = "Some words")
        source.saves.single().result.complete(CaptureResult.Saved)
        runCurrent()

        assertEquals(listOf("", ""), listOf(state.title, state.about))
        assertEquals(DesignR.string.shell_close, state.dismissLabel)
        assertEquals(Captures.web.id, state.boardId)
    }

    @Test
    fun `a save refreshes the Boards counts`() = runTest(main) {
        val requests = collected()
        saving("A title")
        source.saves.single().result.complete(CaptureResult.Saved)
        runCurrent()

        assertEquals(listOf(CaptureEffect.SAVED), requests)
    }

    @Test
    fun `a refused save asks for no Boards refresh`() = runTest(main) {
        val requests = collected()
        saving("A title")
        source.saves.single().result.complete(CaptureResult.BacklogFull)
        runCurrent()

        assertEquals(emptyList<CaptureEffect>(), requests)
        assertEquals(CaptureNotice.of(CaptureResult.BacklogFull), state.notice)
        assertEquals(DesignR.string.capture_cancel, state.dismissLabel)
    }

    @Test
    fun `a board no longer shared drops from the picker`() = runTest(main) {
        saving("A title")
        source.saves.single().result.complete(CaptureResult.Forbidden)
        runCurrent()

        assertFalse(state.boards.any { board -> board.id == Captures.web.id })
        assertEquals(Captures.personal.id, state.boardId)
        assertEquals(CaptureText(DesignR.string.capture_forbidden), state.notice?.text)
        assertEquals("A title", state.title)
    }

    @Test
    fun `a board that is gone drops from the picker`() = runTest(main) {
        saving("A title")
        source.saves.single().result.complete(CaptureResult.BoardGone)
        runCurrent()

        assertFalse(state.boards.any { board -> board.id == Captures.web.id })
        assertEquals(CaptureText(DesignR.string.capture_board_gone), state.notice?.text)
    }

    @Test
    fun `sign-out forgets the last board`() = runTest(main) {
        saving("A title")
        source.saves.single().result.complete(CaptureResult.Saved)
        runCurrent()

        viewModel.forget()
        source.last = null
        assertEquals(CaptureUiState(), state)
        assertEquals(listOf(false, null), listOf(handle.get<Boolean>("capture_open"), handle.get<Int>("capture_board")))
        opened()
        assertEquals(Captures.api.id, state.boardId)
    }

    @Test
    fun `a write after sign-out is ignored`() = runTest(main) {
        val requests = collected()
        saving("A title")
        viewModel.forget()
        source.saves.single().result.complete(CaptureResult.Saved)
        runCurrent()

        assertEquals(CaptureUiState(), state)
        assertEquals(emptyList<CaptureEffect>(), requests)
    }

    @Test
    fun `a boards answer after sign-out is ignored`() = runTest(main) {
        viewModel.open()
        runCurrent()
        viewModel.forget()
        source.answer()
        runCurrent()

        assertEquals(CaptureUiState(), state)
    }

    @Test
    fun `a server that can't be reached shows Reload`() = runTest(main) {
        viewModel.open()
        runCurrent()
        source.loads.single().complete(CaptureLoad.Failed)
        runCurrent()

        assertEquals(CaptureProblem.UNREACHABLE, state.loadProblem)
        assertTrue(state.loadProblem?.reloads == true)
        assertEquals(CaptureText.verbatim(""), state.boardValue)
        viewModel.load()
        runCurrent()
        source.answer()
        runCurrent()

        assertNull(state.loadProblem)
        assertEquals(Captures.personal.id, state.boardId)
    }

    @Test
    fun `offline with nothing saved shows its state without Reload`() = runTest(main) {
        source.network.value = false
        viewModel.open()
        runCurrent()
        source.loads.single().complete(CaptureLoad.Failed)
        runCurrent()

        assertEquals(CaptureProblem.NOTHING_SAVED, state.loadProblem)
        assertFalse(state.loadProblem?.reloads == true)
    }

    @Test
    fun `offline shows why Save waits and coming back online loads the boards again`() = runTest(main) {
        opened()
        viewModel.typeTitle("A title")
        source.network.value = false
        runCurrent()

        assertEquals(DesignR.string.capture_needs_connection, state.offlineLine)
        assertFalse(state.canSave)
        source.network.value = true
        runCurrent()

        assertNull(state.offlineLine)
        assertEquals(2, source.loads.size)
    }

    @Test
    fun `boards kept on the device show while the server is out of reach`() = runTest(main) {
        viewModel.open()
        runCurrent()
        source.loads.single().complete(CaptureLoad.Kept(listOf(Captures.personal)))
        runCurrent()

        assertEquals(listOf(Captures.personal), state.boards)
        assertNull(state.loadProblem)
    }

    @Test
    fun `no board to save to says so`() = runTest(main) {
        opened(boards = emptyList())

        assertEquals(DesignR.string.capture_no_boards, state.noBoardsLine)
        assertFalse(state.canPickBoard)
        assertNull(state.boardId)
    }

    @Test
    fun `a 255-character title is sent whole`() = runTest(main) {
        saving(Captures.longestTitle)

        assertEquals(255, source.saves.single().title.length)
    }

    @Test
    fun `a rotation with the form filled in keeps it and loads no boards again`() = runTest(main) {
        opened()
        viewModel.choose(Captures.web.id)
        viewModel.choose(CaptureKind.DEFECT)
        viewModel.typeTitle("Half typed")
        viewModel.typeAbout("Words")
        viewModel.open()
        runCurrent()

        assertEquals(1, source.loads.size)
        val restored = CaptureViewModel(Lazy { source }, handle)
        val form = restored.uiState.value
        assertEquals(
            listOf(true, Captures.web.id, CaptureKind.DEFECT, "Half typed", "Words"),
            listOf(form.open, form.boardId, form.kind, form.title, form.about)
        )
    }

    @Test
    fun `a form restored after the process ended keeps its board when it is offered`() = runTest(main) {
        handle["capture_open"] = true
        handle["capture_board"] = Captures.web.id
        val restored = CaptureViewModel(Lazy { source }, handle)
        restored.open()
        runCurrent()
        source.answer()
        runCurrent()

        assertEquals(Captures.web.id, restored.uiState.value.boardId)
    }

    @Test
    fun `the form takes no change while a save is on its way`() = runTest(main) {
        saving("A title")
        viewModel.typeTitle("Changed")
        viewModel.typeAbout("Changed")
        viewModel.choose(CaptureKind.DEFECT)
        viewModel.openMenu()
        viewModel.dismiss()

        assertEquals(
            listOf("A title", "", CaptureKind.WORK, false, true),
            listOf(state.title, state.about, state.kind, state.menuOpen, state.open)
        )
        assertFalse(state.canDismiss)
    }

    @Test
    fun `Cancel closes the sheet and the next open starts on an empty form`() = runTest(main) {
        val requests = collected()
        opened()
        viewModel.typeTitle("Thrown away")
        viewModel.dismiss()
        runCurrent()

        assertEquals(listOf(CaptureEffect.CLOSED), requests)
        assertFalse(state.open)
        opened()
        assertEquals("", state.title)
    }

    @Test
    fun `choosing a board from the menu closes it`() = runTest(main) {
        opened()
        viewModel.openMenu()
        assertTrue(state.menuOpen)
        viewModel.choose(Captures.api.id)

        assertEquals(listOf(Captures.api.id, false), listOf(state.boardId, state.menuOpen))
    }

    @Test
    fun `a board the menu does not offer is not chosen`() = runTest(main) {
        opened()
        viewModel.choose(999)

        assertEquals(Captures.personal.id, state.boardId)
    }

    /** Opens the sheet and answers its boards with [boards]. */
    private fun TestScope.opened(boards: List<Board> = Captures.all) {
        viewModel.open()
        runCurrent()
        source.answer(boards)
        runCurrent()
    }

    /** Opens the sheet on Web app with [title] typed and presses Save, leaving the save unanswered. */
    private fun TestScope.saving(title: String, about: String = "") {
        opened()
        viewModel.choose(Captures.web.id)
        viewModel.typeTitle(title)
        viewModel.typeAbout(about)
        viewModel.save()
        runCurrent()
    }

    private fun TestScope.collected(): List<CaptureEffect> {
        val requests = mutableListOf<CaptureEffect>()
        backgroundScope.launch { viewModel.requests.collect { request -> requests += request } }
        return requests
    }
}
