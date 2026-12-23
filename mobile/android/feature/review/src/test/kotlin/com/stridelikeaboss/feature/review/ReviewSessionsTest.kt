package com.stridelikeaboss.feature.review

import androidx.lifecycle.SavedStateHandle
import androidx.test.ext.junit.runners.AndroidJUnit4
import dagger.Lazy
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/** The app comes back at Sign in after Android ended its process: no review shows before the shell forgets. */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(AndroidJUnit4::class)
class ReviewSessionsTest {
    private val main = StandardTestDispatcher()
    private val notes = SavedStateHandle()
    private val files = SavedStateHandle()

    // Built after setMain, whose Main its scope keeps.
    private val queue by lazy { ReviewQueueViewModel(Lazy { FakeReviewQueue() }, FIXED_CLOCK) }

    @Before
    fun setMain() {
        Dispatchers.setMain(main)
    }

    @After
    fun resetMain() {
        Dispatchers.resetMain()
    }

    @Test
    fun `the last person's open sheet does not open for the next one`() = runTest(main) {
        drafted()

        val changes = changes()
        ReviewSessions(queue, changes, diff()).forget()
        changes.resume(seatCountTarget())

        assertFalse(changes.uiState.value.open)
    }

    @Test
    fun `the last person's notes are not in the sheet the next one opens`() = runTest(main) {
        drafted()

        val changes = changes()
        ReviewSessions(queue, changes, diff()).forget()
        changes.open(seatCountTarget())
        runCurrent()

        assertEquals("", changes.uiState.value.text)
    }

    @Test
    fun `nothing the last person typed or picked stays saved`() = runTest(main) {
        drafted()
        picked()
        assertTrue(notes.keys().isNotEmpty() && files.keys().isNotEmpty())

        ReviewSessions(queue, changes(), diff()).forget()

        assertEquals(emptySet<String>(), notes.keys() + files.keys())
    }

    @Test
    fun `the next person's workspace opens on its first file`() = runTest(main) {
        picked()

        val diff = diff()
        ReviewSessions(queue, changes(), diff).forget()
        diff.openBeside(Reviews.TASK_ID, Reviews.seatCount)
        runCurrent()

        assertEquals(0, diff.uiState.value.page)
        assertFalse(diff.uiState.value.chosen)
    }

    @Test
    fun `the queue is forgotten with them`() = runTest(main) {
        val sessions = ReviewSessions(queue, changes(), diff())
        sessions.start()
        runCurrent()
        assertTrue(queue.uiState.value.hasAnswer)

        sessions.forget()

        assertFalse(queue.uiState.value.hasAnswer)
    }

    private fun changes() = RequestChangesViewModel(
        RequestChangesFlow(Lazy { FakeChangesSource() }, CountingKeys()),
        Lazy { FakeReviewSource() },
        notes
    )

    private fun diff() = DiffViewModel(Lazy { FakeReviewFileSource() }, Lazy { FakeReviewSource() }, files)

    private fun TestScope.drafted() {
        val changes = changes()
        changes.open(seatCountTarget())
        changes.type("Rotate the keys.")
        runCurrent()
    }

    private fun TestScope.picked() {
        val diff = diff()
        diff.openBeside(Reviews.TASK_ID, Reviews.seatCount)
        diff.showFile("test/kanban/organizations_test.exs")
        runCurrent()
    }
}
