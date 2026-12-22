package com.stridelikeaboss.feature.boards

import com.stridelikeaboss.core.data.CachedTask
import com.stridelikeaboss.core.data.TaskDetail
import dagger.Lazy
import java.time.Instant
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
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

/** The task screen's view model over a fake source. */
class TaskDetailViewModelTest {
    // One scheduler for Main and the test body, so runTest drives the view model's scope.
    private val main = StandardTestDispatcher()
    private val source = FakeTaskSource()
    private val viewModel = TaskDetailViewModel(Lazy { source })

    private val state: TaskDetailUiState get() = viewModel.uiState.value
    private val task: TaskContent get() = requireNotNull(state.task) { "no task shown" }

    @Before
    fun setMain() {
        Dispatchers.setMain(main)
    }

    @After
    fun resetMain() {
        Dispatchers.resetMain()
    }

    @Test
    fun `shows criteria, key files and security notes`() = runTest(main) {
        opened()

        assertEquals(listOf("The table lists every member", "Each row shows the role"), task.criteria)
        assertEquals(
            listOf(
                TaskKeyFileRow("lib/kanban/orgs.ex", null),
                TaskKeyFileRow("lib/kanban_web/live/org_live/members.ex", "New table")
            ),
            task.keyFiles
        )
        assertEquals(listOf("Only organization admins see email addresses"), task.securityNotes)
        assertEquals(TaskScreenContent.TASK, state.content)
    }

    @Test
    fun `a captured task with no criteria shows the empty line`() = runTest(main) {
        opened(Tasks.captured)

        assertEquals(emptyList<String>(), task.criteria)
        assertNull(task.description)
        assertEquals(emptyList<TaskKeyFileRow>(), task.keyFiles)
        assertEquals(TaskItem.SECTIONS, state.items.drop(1))
    }

    @Test
    fun `404 shows the task is gone and offers the web`() = runTest(main) {
        viewModel.open(TaskTarget(Tasks.TASK_ID, Tasks.BOARD_ID))
        runCurrent()
        source.loads.single().gone()
        runCurrent()

        assertEquals(TaskScreenContent.GONE, state.content)
        assertEquals(listOf(TaskItem.GONE), state.items)
        assertTrue(state.canOpenOnWeb)
        viewModel.openOnWeb()
        assertEquals(TaskEffect.OpenOnWeb(Tasks.BOARD_ID, Tasks.TASK_ID), viewModel.requests.first())
    }

    @Test
    fun `a gone task opened with no board cannot open the web`() = runTest(main) {
        viewModel.open(TaskTarget(Tasks.TASK_ID))
        runCurrent()
        source.loads.single().gone()
        runCurrent()

        assertFalse(state.canOpenOnWeb)
    }

    @Test
    fun `a gone task does not show the cached copy`() = runTest(main) {
        source.saved = CachedTask(Tasks.memberTable, SAVED_AT)
        viewModel.open(TaskTarget(Tasks.TASK_ID, Tasks.BOARD_ID))
        runCurrent()
        source.loads.single().gone()
        runCurrent()

        assertNull(state.task)
        assertEquals(TaskScreenContent.GONE, state.content)
    }

    @Test
    fun `a reload that fails after a 404 keeps the task gone`() = runTest(main) {
        source.saved = CachedTask(Tasks.memberTable, SAVED_AT)
        viewModel.open(TaskTarget(Tasks.TASK_ID, Tasks.BOARD_ID))
        runCurrent()
        source.loads.single().gone()
        runCurrent()
        source.network.value = false
        runCurrent()
        source.network.value = true
        runCurrent()

        source.loads.last().fail()
        runCurrent()

        assertEquals(2, source.loads.size)
        assertNull(state.task)
        assertEquals(TaskScreenContent.GONE, state.content)
    }

    @Test
    fun `opens scrolled to comments`() = runTest(main) {
        opened(target = TaskTarget(Tasks.TASK_ID, Tasks.BOARD_ID, opensAtComments = true))

        assertTrue(state.pendingScroll)
        assertTrue(state.ringsComments)
        assertEquals(state.items.indexOf(TaskItem.COMMENTS), state.commentsIndex)
        viewModel.didScroll()
        assertFalse(state.pendingScroll)
        assertTrue(state.ringsComments)
    }

    @Test
    fun `the scroll waits until the task shows`() = runTest(main) {
        viewModel.open(TaskTarget(Tasks.TASK_ID, Tasks.BOARD_ID, opensAtComments = true))
        runCurrent()

        assertEquals(TaskScreenContent.LOADING, state.content)
        assertFalse(state.pendingScroll)
        assertFalse(state.ringsComments)
    }

    @Test
    fun `a task opened from the board is not ringed`() = runTest(main) {
        opened()

        assertFalse(state.pendingScroll)
        assertFalse(state.ringsComments)
    }

    @Test
    fun `an archived task shows the archived notice`() = runTest(main) {
        opened(Tasks.memberTable.copy(archived = true))

        assertEquals(TaskItem.ARCHIVED, state.items[1])
    }

    @Test
    fun `a task archived while open shows the archived notice`() = runTest(main) {
        opened()
        source.network.value = false
        runCurrent()
        source.network.value = true
        runCurrent()

        source.loads.last().answer(Tasks.memberTable.copy(archived = true), LATER)
        runCurrent()

        assertEquals(TaskItem.ARCHIVED, state.items[1])
    }

    @Test
    fun `a task deleted while open shows it gone and still opens the web`() = runTest(main) {
        opened(target = TaskTarget(Tasks.TASK_ID))
        source.network.value = false
        runCurrent()
        source.network.value = true
        runCurrent()

        source.loads.last().gone()
        runCurrent()

        assertNull(state.task)
        assertEquals(TaskScreenContent.GONE, state.content)
        assertTrue(state.canOpenOnWeb)
        viewModel.openOnWeb()
        assertEquals(TaskEffect.OpenOnWeb(Tasks.BOARD_ID, Tasks.TASK_ID), viewModel.requests.first())
    }

    @Test
    fun `a long description is kept whole, its lines included`() = runTest(main) {
        opened(Tasks.longDescription)

        assertEquals(Tasks.LONG_DESCRIPTION, task.description)
    }

    @Test
    fun `a network drop during a reload shows offline at once`() = runTest(main) {
        opened()
        source.network.value = false
        runCurrent()
        source.network.value = true
        runCurrent()

        source.network.value = false
        runCurrent()

        assertEquals(2, source.loads.size)
        assertTrue(state.isOffline)
        assertEquals(Tasks.NOW, state.offlineSince)
    }

    @Test
    fun `a task not archived shows no archived notice`() = runTest(main) {
        opened()

        assertFalse(TaskItem.ARCHIVED in state.items)
    }

    @Test
    fun `shows the last 20 comments oldest first`() = runTest(main) {
        opened(Tasks.memberTable.copy(comments = Tasks.comments(25).reversed()))

        assertEquals((6..25).map { number -> "Comment $number" }, task.comments.map(TaskCommentRow::content))
        assertTrue(task.hasMoreComments)
    }

    @Test
    fun `a comment an agent wrote is under the agent's name`() = runTest(main) {
        opened()

        assertEquals(listOf("Sam Rivera", "Claude"), task.comments.map(TaskCommentRow::author))
    }

    @Test
    fun `the already-decided flag shows the notice`() = runTest(main) {
        opened(target = TaskTarget(Tasks.TASK_ID, Tasks.BOARD_ID, reviewDecided = true))

        assertEquals(listOf(TaskItem.HEADER, TaskItem.DECIDED), state.items.take(2))
    }

    @Test
    fun `no flag shows no decided notice`() = runTest(main) {
        opened()

        assertFalse(TaskItem.DECIDED in state.items)
    }

    @Test
    fun `a failed load shows the cached copy marked offline`() = runTest(main) {
        source.saved = CachedTask(Tasks.memberTable, SAVED_AT)
        viewModel.open(TaskTarget(Tasks.TASK_ID, Tasks.BOARD_ID))
        runCurrent()
        source.loads.single().fail()
        runCurrent()

        assertEquals("W2701", task.identifier)
        assertEquals(SAVED_AT, state.offlineSince)
        assertEquals(TaskItem.OFFLINE, state.items.first())
    }

    @Test
    fun `a failed load with nothing saved says so`() = runTest(main) {
        viewModel.open(TaskTarget(Tasks.TASK_ID, Tasks.BOARD_ID))
        runCurrent()
        source.loads.single().fail()
        runCurrent()

        assertEquals(TaskScreenContent.NOTHING_SAVED, state.content)
        assertEquals(listOf(TaskItem.NOTHING_SAVED), state.items)
    }

    @Test
    fun `a failed reload keeps the task shown, marked offline`() = runTest(main) {
        opened()
        source.network.value = false
        runCurrent()
        source.network.value = true
        runCurrent()
        source.loads.last().fail()
        runCurrent()

        assertEquals(Tasks.NOW, state.offlineSince)
        assertEquals("W2701", task.identifier)
    }

    @Test
    fun `offline shows the task with when it was fetched`() = runTest(main) {
        opened()
        source.network.value = false
        runCurrent()

        assertTrue(state.isOffline)
        assertEquals(Tasks.NOW, state.offlineSince)
    }

    @Test
    fun `the network coming back fetches the task again`() = runTest(main) {
        opened()
        source.network.value = false
        runCurrent()
        source.network.value = true
        runCurrent()

        assertEquals(2, source.loads.size)
        source.loads.last().answer(Tasks.memberTable.copy(title = "Renamed"), LATER)
        runCurrent()
        assertEquals("Renamed", task.title)
        assertNull(state.offlineSince)
    }

    @Test
    fun `only the latest load's answer shows`() = runTest(main) {
        opened()
        source.network.value = false
        runCurrent()
        source.network.value = true
        runCurrent()
        val first = source.loads.first()

        first.answer(Tasks.memberTable.copy(title = "Stale"))
        runCurrent()

        assertEquals("Add the member table", task.title)
    }

    @Test
    fun `an answer for a closed screen is dropped`() = runTest(main) {
        viewModel.open(TaskTarget(Tasks.TASK_ID, Tasks.BOARD_ID))
        runCurrent()
        val late = source.loads.single()
        viewModel.leave(TaskTarget(Tasks.TASK_ID, Tasks.BOARD_ID), changingConfigurations = false)

        late.answer(Tasks.memberTable)
        runCurrent()

        assertEquals(false, late.shown)
        assertNull(state.task)
    }

    @Test
    fun `a rotation keeps the task and loads nothing again`() = runTest(main) {
        val target = TaskTarget(Tasks.TASK_ID, Tasks.BOARD_ID)
        opened(target = target)
        viewModel.leave(target, changingConfigurations = true)
        viewModel.open(target)
        runCurrent()

        assertEquals(1, source.loads.size)
        assertEquals("W2701", task.identifier)
    }

    @Test
    fun `opening another task forgets the first`() = runTest(main) {
        opened()
        viewModel.open(TaskTarget(Tasks.captured.id, Tasks.BOARD_ID))
        runCurrent()

        assertNull(state.task)
        assertEquals(Tasks.captured.id, source.loads.last().taskId)
    }

    @Test
    fun `a task opened in another's place stays when the old screen goes`() = runTest(main) {
        val second = TaskTarget(Tasks.captured.id, Tasks.BOARD_ID)
        opened()

        viewModel.open(second)
        viewModel.leave(TaskTarget(Tasks.TASK_ID, Tasks.BOARD_ID), changingConfigurations = false)
        runCurrent()

        assertEquals(second, state.target)
    }

    @Test
    fun `open on the web waits for a board`() = runTest(main) {
        viewModel.open(TaskTarget(Tasks.TASK_ID))
        runCurrent()

        assertFalse(state.canOpenOnWeb)
        source.loads.single().answer(Tasks.memberTable)
        runCurrent()
        assertTrue(state.canOpenOnWeb)
        viewModel.openOnWeb()
        assertEquals(TaskEffect.OpenOnWeb(Tasks.BOARD_ID, Tasks.TASK_ID), viewModel.requests.first())
    }

    private fun TestScope.opened(
        detail: TaskDetail = Tasks.memberTable,
        target: TaskTarget = TaskTarget(detail.id, detail.boardId)
    ) {
        viewModel.open(target)
        runCurrent()
        source.loads.last().answer(detail)
        runCurrent()
    }

    private companion object {
        val SAVED_AT: Instant = Instant.parse("2026-11-20T18:00:00Z")
        val LATER: Instant = Instant.parse("2026-11-21T11:00:00Z")
    }
}
