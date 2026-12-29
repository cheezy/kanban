package com.stridelikeaboss.feature.review

import androidx.lifecycle.SavedStateHandle
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.data.Review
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

/** Which file of a review the person chose, which a fold and the app's process ending keep. */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(AndroidJUnit4::class)
class DiffChosenFileTest {
    // One scheduler for Main and the test body, so runTest drives the view model's scope.
    private val main = StandardTestDispatcher()
    private val reviews = FakeReviewSource()
    private val saved = SavedStateHandle()
    private val viewModel by lazy(::model)

    private val state: DiffUiState get() = viewModel.uiState.value

    @Before
    fun setMain() {
        Dispatchers.setMain(main)
    }

    @After
    fun resetMain() {
        Dispatchers.resetMain()
    }

    @Test
    fun `the first file beside the spec is not one the person chose`() = runTest(main) {
        beside()

        assertEquals(FIRST, state.shownFile?.index)
        assertFalse(state.chosen)
    }

    @Test
    fun `a picked file is chosen, the first one too`() = runTest(main) {
        beside()

        viewModel.showFile(requireNotNull(state.shownFile).path)

        assertEquals(FIRST, state.shownFile?.index)
        assertTrue(state.chosen)
    }

    @Test
    fun `a file turned to is chosen`() = runTest(main) {
        beside()

        viewModel.next()

        assertTrue(state.chosen)
    }

    @Test
    fun `the file shown again is not chosen by that`() = runTest(main) {
        beside()

        viewModel.showPage(state.page)

        assertFalse(state.chosen)
    }

    @Test
    fun `a file the phone opened is chosen`() = runTest(main) {
        viewModel.open(Reviews.TASK_ID, FIRST)
        runCurrent()

        assertTrue(state.chosen)
    }

    @Test
    fun `new files keep the chosen one`() = runTest(main) {
        beside()
        viewModel.showFile(TESTS)

        beside(Reviews.seatCount.copy(filesVersion = "newer"))

        assertEquals(TESTS, state.shownFile?.path)
        assertTrue(state.chosen)
    }

    @Test
    fun `new files keep the first one not chosen`() = runTest(main) {
        beside()

        beside(Reviews.seatCount.copy(filesVersion = "newer"))

        assertFalse(state.chosen)
    }

    @Test
    fun `new files without the chosen one go back to the first`() = runTest(main) {
        beside()
        viewModel.showFile(TESTS)

        val left = Reviews.seatCount.files.filterNot { file -> file.path == TESTS }
        beside(Reviews.seatCount.copy(filesVersion = "newer", files = left))

        assertEquals(FIRST, state.shownFile?.index)
        assertFalse(state.chosen)
    }

    @Test
    fun `the page turned to comes back after the process ended`() = runTest(main) {
        viewModel.open(Reviews.TASK_ID, FIRST)
        runCurrent()
        viewModel.showFile(TESTS)
        runCurrent()

        val again = model()
        again.open(Reviews.TASK_ID, FIRST)
        runCurrent()

        assertEquals(TESTS, again.uiState.value.shownFile?.path)
    }

    @Test
    fun `another file tapped after the process ended shows itself`() = runTest(main) {
        viewModel.open(Reviews.TASK_ID, FIRST)
        runCurrent()
        viewModel.showFile(TESTS)
        runCurrent()

        val again = model()
        again.open(Reviews.TASK_ID, 0)
        runCurrent()

        assertEquals(0, again.uiState.value.shownFile?.index)
    }

    @Test
    fun `the workspace opens on the chosen file after the process ended`() = runTest(main) {
        beside()
        viewModel.showFile(TESTS)
        runCurrent()

        val again = model()
        again.openBeside(Reviews.TASK_ID, Reviews.seatCount)
        runCurrent()

        assertEquals(TESTS, again.uiState.value.shownFile?.path)
        assertTrue(again.uiState.value.chosen)
    }

    @Test
    fun `another review opens on its own first file after the process ended`() = runTest(main) {
        beside()
        viewModel.showFile(TESTS)
        runCurrent()

        val again = model()
        again.openBeside(OTHER, Reviews.seatCount.copy(taskId = OTHER))
        runCurrent()

        assertEquals(FIRST, again.uiState.value.shownFile?.index)
    }

    @Test
    fun `a process that ends twice before the files come still keeps the file`() = runTest(main) {
        beside()
        viewModel.showFile(TESTS)
        runCurrent()
        reviews.holdNext()
        model().open(Reviews.TASK_ID, TESTS_INDEX)
        runCurrent()

        val again = model()
        again.openBeside(Reviews.TASK_ID, Reviews.seatCount)
        runCurrent()

        assertEquals(TESTS, again.uiState.value.shownFile?.path)
    }

    @Test
    fun `only ids are kept, and none once the files are left`() = runTest(main) {
        beside()
        viewModel.showFile(TESTS)
        runCurrent()
        val ids: List<Int?> = saved.keys().sorted().map { key -> saved[key] }
        assertEquals(listOf(null, TESTS_INDEX, Reviews.TASK_ID), ids)

        viewModel.leave(Reviews.TASK_ID, changingConfigurations = false)
        runCurrent()

        assertEquals(emptySet<String>(), saved.keys())
    }

    @Test
    fun `a review has a picked file once the person picked one`() = runTest(main) {
        beside()
        viewModel.showFile(TESTS)

        assertTrue(viewModel.hasPicked(Reviews.TASK_ID))
    }

    @Test
    fun `the first file standing in is not a picked one`() = runTest(main) {
        beside()

        assertFalse(viewModel.hasPicked(Reviews.TASK_ID))
    }

    @Test
    fun `a file picked in one review is not another review's`() = runTest(main) {
        beside()
        viewModel.showFile(TESTS)

        assertFalse(viewModel.hasPicked(OTHER))
    }

    @Test
    fun `a file picked before the process ended is still a picked one`() = runTest(main) {
        assertTrue(endedOnAPickedFile().hasPicked(Reviews.TASK_ID))
    }

    @Test
    fun `a file picked before the process ended is not another review's`() = runTest(main) {
        assertFalse(endedOnAPickedFile().hasPicked(OTHER))
    }

    @Test
    fun `a review left after the process ended forgets a file never shown again`() = runTest(main) {
        val again = endedOnAPickedFile()
        again.enter(Reviews.TASK_ID)

        again.leave(Reviews.TASK_ID, changingConfigurations = false)
        runCurrent()

        assertEquals(emptySet<String>(), saved.keys())
        assertFalse(again.hasPicked(Reviews.TASK_ID))
    }

    @Test
    fun `a review left after the process ended opens on its first file the next time`() = runTest(main) {
        val again = endedOnAPickedFile()
        again.enter(Reviews.TASK_ID)
        again.leave(Reviews.TASK_ID, changingConfigurations = false)
        runCurrent()

        again.openBeside(Reviews.TASK_ID, Reviews.seatCount)
        runCurrent()

        assertEquals(FIRST, again.uiState.value.shownFile?.index)
        assertFalse(again.uiState.value.chosen)
    }

    @Test
    fun `a rotation after the process ended keeps the file never shown again`() = runTest(main) {
        val again = endedOnAPickedFile()
        again.enter(Reviews.TASK_ID)

        again.leave(Reviews.TASK_ID, changingConfigurations = true)
        runCurrent()

        assertTrue(again.hasPicked(Reviews.TASK_ID))
    }

    @Test
    fun `an unfold after the process ended keeps the file for the workspace`() = runTest(main) {
        val again = endedOnAPickedFile()
        again.enter(Reviews.TASK_ID)

        again.leave(Reviews.TASK_ID, changingConfigurations = false)
        again.enter(Reviews.TASK_ID)
        runCurrent()
        again.openBeside(Reviews.TASK_ID, Reviews.seatCount)
        runCurrent()

        assertEquals(TESTS, again.uiState.value.shownFile?.path)
    }

    @Test
    fun `another review left after the process ended keeps the file`() = runTest(main) {
        val again = endedOnAPickedFile()
        again.enter(OTHER)

        again.leave(OTHER, changingConfigurations = false)
        runCurrent()

        assertTrue(again.hasPicked(Reviews.TASK_ID))
    }

    /** The view model of an app whose process ended with a file picked in the workspace, before any file shows. */
    private fun TestScope.endedOnAPickedFile(): DiffViewModel {
        beside()
        viewModel.showFile(TESTS)
        runCurrent()
        return model()
    }

    private fun model() = DiffViewModel(Lazy { FakeReviewFileSource() }, Lazy { reviews }, saved)

    private fun TestScope.beside(review: Review = Reviews.seatCount) {
        viewModel.openBeside(Reviews.TASK_ID, review)
        runCurrent()
    }

    private companion object {
        /** The flagged file, which pages first. */
        const val FIRST = 2
        const val TESTS = "test/kanban/organizations_test.exs"
        const val TESTS_INDEX = 3
        const val OTHER = 2694
    }
}
