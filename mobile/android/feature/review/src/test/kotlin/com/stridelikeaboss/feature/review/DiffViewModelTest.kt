package com.stridelikeaboss.feature.review

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.data.CachedReview
import com.stridelikeaboss.core.data.CachedReviewFile
import com.stridelikeaboss.core.data.DecisionError
import com.stridelikeaboss.core.data.DiffLanguage
import com.stridelikeaboss.core.data.ReviewFileMove
import com.stridelikeaboss.core.data.ReviewFileNote
import com.stridelikeaboss.core.data.ReviewFileTarget
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.HighlightClass
import dagger.Lazy
import java.util.Locale
import kotlinx.coroutines.Dispatchers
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
import org.junit.runner.RunWith

/** The file screen's view model over fake sources of the review and its files. */
@RunWith(AndroidJUnit4::class)
class DiffViewModelTest {
    // One scheduler for Main and the test body, so runTest drives the view model's scope.
    private val main = StandardTestDispatcher()
    private val files = FakeReviewFileSource()
    private val reviews = FakeReviewSource()

    // Built after setMain: its scope is made with it, for the title, and keeps the Main it was made with.
    private val viewModel by lazy { DiffViewModel(Lazy { files }, Lazy { reviews }) }

    private val state: DiffUiState get() = viewModel.uiState.value
    private val shown: DiffPageUi get() = state.page(state.page)
    private val content: DiffContent get() = requireNotNull(shown.content) { "no file shown" }

    @Before
    fun setMain() {
        Dispatchers.setMain(main)
        files.answer = { target ->
            val diff = if (target.index == Diffs.heex.index) Diffs.heex else Diffs.of(target.index, target.path)
            FakeReviewFileSource.Answer.Shown(diff)
        }
    }

    @After
    fun resetMain() {
        Dispatchers.resetMain()
    }

    @Test
    fun `places a note at its line`() = runTest(main) {
        opened(index = Diffs.heex.index)

        val note = content.rows.filterIsInstance<DiffRow.Note>().single()
        val before = content.rows[content.rows.indexOf(note) - 1] as DiffRow.Line
        assertEquals(Diffs.NOTE, note.note.text)
        assertEquals(DiffReviewer.PATTERNS, note.note.reviewer)
        assertEquals(12, before.content.newNumber)
        assertEquals(content.rows.last(), note)
    }

    @Test
    fun `a whole-file note shows above the diff`() = runTest(main) {
        opened(index = Diffs.heex.index)

        assertEquals(listOf(Diffs.FILE_NOTE), content.fileNotes.map { note -> note.text })
        assertEquals(DiffReviewer.TESTING, content.fileNotes.single().reviewer)
    }

    @Test
    fun `a note on a line outside the diff shows above it`() = runTest(main) {
        val outside =
            ReviewFileNote(line = 99, anchored = true, severity = "minor", category = "security", description = "x")
        files.answer = { FakeReviewFileSource.Answer.Shown(Diffs.heex.copy(notes = listOf(outside))) }
        opened(index = Diffs.heex.index)

        assertEquals(listOf("x"), content.fileNotes.map { note -> note.text })
        assertTrue(content.rows.none { row -> row is DiffRow.Note })
    }

    @Test
    fun `a note on a removed line's number goes under the added line that has it`() = runTest(main) {
        val onEleven =
            ReviewFileNote(line = 11, anchored = true, severity = "minor", category = "pitfall", description = "y")
        files.answer = { FakeReviewFileSource.Answer.Shown(Diffs.heex.copy(notes = listOf(onEleven))) }
        opened(index = Diffs.heex.index)

        val note = content.rows.filterIsInstance<DiffRow.Note>().single()
        assertEquals(3, note.place)
    }

    @Test
    fun `a note with no text shows nothing`() = runTest(main) {
        val blank =
            ReviewFileNote(line = 12, anchored = true, severity = "minor", category = "testing", description = " ")
        files.answer = { FakeReviewFileSource.Answer.Shown(Diffs.heex.copy(notes = listOf(blank))) }
        opened(index = Diffs.heex.index)

        assertTrue(content.fileNotes.isEmpty())
        assertTrue(content.rows.none { row -> row is DiffRow.Note })
    }

    @Test
    fun `highlighting comes from the server's classes`() = runTest(main) {
        files.answer = { FakeReviewFileSource.Answer.Shown(Diffs.admin.copy(index = Diffs.heex.index)) }
        opened(index = Diffs.heex.index)

        val spans = content.rows.filterIsInstance<DiffRow.Line>().single().content.spans
        assertEquals(listOf(HighlightClass.Keyword, HighlightClass.Module), spans.map { span -> span.kind })
        assertEquals(DesignR.string.diff_language_elixir, content.language)
    }

    @Test
    fun `plain text when the language has no lexer`() = runTest(main) {
        val plain = Diffs.heex.copy(
            language = DiffLanguage.PLAIN,
            lines = listOf(Diffs.line("add", null, 1, Diffs.span("# Seats", "plain")))
        )
        files.answer = { FakeReviewFileSource.Answer.Shown(plain) }
        opened(index = Diffs.heex.index)

        val line = content.rows.filterIsInstance<DiffRow.Line>().single()
        assertEquals(DesignR.string.diff_language_plain, content.language)
        assertEquals(listOf(HighlightClass.Plain), line.content.spans.map { span -> span.kind })
    }

    @Test
    fun `a language this build does not know shows no name`() = runTest(main) {
        files.answer = { FakeReviewFileSource.Answer.Shown(Diffs.heex.copy(language = DiffLanguage.OTHER)) }
        opened(index = Diffs.heex.index)

        assertNull(content.language)
    }

    @Test
    fun `a capped diff shows its notice`() = runTest(main) {
        files.answer = { FakeReviewFileSource.Answer.Shown(Diffs.heex.copy(truncated = true)) }
        opened(index = Diffs.heex.index)

        assertTrue(content.isCapped)
    }

    @Test
    fun `a file with no lines shows it is empty`() = runTest(main) {
        files.answer = { FakeReviewFileSource.Answer.Shown(Diffs.heex.copy(lines = emptyList(), notes = emptyList())) }
        opened(index = Diffs.heex.index)

        assertTrue(content.isEmpty)
        assertFalse(Diffs.heex.let(::DiffContent).isEmpty)
    }

    @Test
    fun `the header counts read in words and the place counts every file`() = runTest(main) {
        opened(index = Diffs.heex.index)

        assertEquals("+9", content.addedText(Locale.US))
        assertEquals(ReviewText(DesignR.plurals.review_lines_added, listOf(9), 9), content.addedReading)
        assertEquals(ReviewText(DesignR.string.diff_position, listOf("1", 6)), shown.positionText(Locale.US))
        assertEquals("admin.html.heex", state.title)
    }

    @Test
    fun `the title is the shown file's name`() = runTest(main) {
        opened(index = 0)

        assertEquals("admin.ex", viewModel.title.value)
    }

    @Test
    fun `Next file wraps from the last file to the first`() = runTest(main) {
        opened(index = 4)
        assertEquals(state.pageCount - 1, state.page)

        viewModel.next()
        runCurrent()

        assertEquals(0, state.page)
        assertEquals(Diffs.heex.index, files.asked.last().index)
        assertEquals(DiffPageContent.FILE, shown.screen)
    }

    @Test
    fun `Previous wraps from the first file to the last`() = runTest(main) {
        opened(index = Diffs.heex.index)

        viewModel.previous()
        runCurrent()

        assertEquals(state.pageCount - 1, state.page)
        assertEquals(4, files.asked.last().index)
    }

    @Test
    fun `a file with no stored diff is skipped when paging`() = runTest(main) {
        opened(index = 4)

        val visited = (1..state.pageCount).map {
            viewModel.next()
            runCurrent()
            requireNotNull(state.shownFile).index
        }

        assertEquals(listOf(2, 0, 1, 3, 4), visited)
        assertEquals(5, state.pageCount)
    }

    @Test
    fun `one file disables Previous and Next`() = runTest(main) {
        val one = Reviews.seatCount.copy(files = Reviews.seatCount.files.take(1) + Reviews.seatCount.files.last())
        reviews.saved = CachedReview(one, NOW)
        opened(index = 0)

        viewModel.next()
        viewModel.previous()
        runCurrent()

        assertFalse(state.canPage)
        assertEquals(0, state.page)
        assertEquals(listOf(0), files.asked.map { target -> target.index })
    }

    @Test
    fun `a page shown already asks for nothing again`() = runTest(main) {
        opened(index = Diffs.heex.index)

        viewModel.showPage(0)
        runCurrent()

        assertEquals(1, files.asked.size)
    }

    @Test
    fun `a 409 files_changed reloads and asks again`() = runTest(main) {
        val version = "v2-2026-12-11T11:00:00Z"
        val reloaded = Reviews.seatCount.files.map { file -> if (file.index == 2) file.copy(index = 5) else file }
        val target = ReviewFileTarget(Reviews.TASK_ID, 5, version, Diffs.heex.path)
        files.answer = {
            FakeReviewFileSource.Answer.Shown(
                Diffs.heex.copy(index = 5, filesVersion = version),
                ReviewFileMove(target, reloaded)
            )
        }
        opened(index = Diffs.heex.index)

        assertEquals(version, state.filesVersion)
        assertEquals(5, state.shownFile?.index)
        assertEquals(DiffPageContent.FILE, shown.screen)
        assertEquals(Diffs.heex.path, content.diff.path)
    }

    @Test
    fun `a second 409 shows the file is gone`() = runTest(main) {
        files.answer = { FakeReviewFileSource.Answer.Gone }
        opened(index = Diffs.heex.index)

        assertEquals(DiffScreenContent.FILES, state.screen)
        assertEquals(DiffPageContent.GONE, shown.screen)
    }

    @Test
    fun `a file the review no longer has shows it is gone`() = runTest(main) {
        opened(index = 9)

        assertEquals(DiffScreenContent.GONE, state.screen)
        assertTrue(files.asked.isEmpty())
    }

    @Test
    fun `a review that is gone shows it is gone`() = runTest(main) {
        reviews.answer = { FakeReviewSource.Answer.Gone }
        opened(index = Diffs.heex.index)

        assertEquals(DiffScreenContent.GONE, state.screen)
    }

    @Test
    fun `the cached review's files show before any fetch of the review`() = runTest(main) {
        reviews.saved = CachedReview(Reviews.seatCount, NOW)
        opened(index = Diffs.heex.index)

        assertEquals(0, reviews.loads)
        assertEquals(DiffPageContent.FILE, shown.screen)
    }

    @Test
    fun `a failed file shows the cache's copy marked offline`() = runTest(main) {
        files.saved[Diffs.heex.index] = CachedReviewFile(Diffs.heex, NOW)
        files.answer = { FakeReviewFileSource.Answer.Fail(DecisionError.UNREACHABLE) }
        opened(index = Diffs.heex.index)

        assertEquals(DiffPageContent.FILE, shown.screen)
        assertEquals(NOW, shown.offlineSince)
    }

    @Test
    fun `a failed file with nothing kept says nothing is saved`() = runTest(main) {
        files.answer = { FakeReviewFileSource.Answer.Fail(DecisionError.UNREACHABLE) }
        opened(index = Diffs.heex.index)

        assertEquals(DiffPageContent.NOTHING_SAVED, shown.screen)
    }

    @Test
    fun `a review that cannot be read with nothing kept says nothing is saved`() = runTest(main) {
        reviews.answer = { FakeReviewSource.Answer.Fail(DecisionError.UNREACHABLE) }
        opened(index = Diffs.heex.index)

        assertEquals(DiffScreenContent.NOTHING_SAVED, state.screen)
    }

    @Test
    fun `the network coming back fetches the review that never came`() = runTest(main) {
        reviews.answer = { FakeReviewSource.Answer.Fail(DecisionError.UNREACHABLE) }
        files.network.value = false
        opened(index = Diffs.heex.index)
        reviews.answer = { FakeReviewSource.Answer.Shown(Reviews.seatCount, NOW) }

        files.network.value = true
        runCurrent()

        assertEquals(DiffPageContent.FILE, shown.screen)
    }

    @Test
    fun `the network coming back fetches the page shown again`() = runTest(main) {
        files.network.value = false
        opened(index = Diffs.heex.index)

        files.network.value = true
        runCurrent()

        assertEquals(2, files.asked.size)
    }

    @Test
    fun `an answer for a screen that closed is dropped`() = runTest(main) {
        val gate = files.holdNext()
        opened(index = Diffs.heex.index)

        viewModel.leave(Reviews.TASK_ID, changingConfigurations = false)
        runCurrent()
        gate.complete(FakeReviewFileSource.Answer.Shown(Diffs.heex))
        runCurrent()

        assertNull(state.taskId)
        assertTrue(state.pages.isEmpty())
    }

    @Test
    fun `a rotation keeps the file shown`() = runTest(main) {
        opened(index = Diffs.heex.index)

        viewModel.leave(Reviews.TASK_ID, changingConfigurations = true)
        runCurrent()
        viewModel.open(Reviews.TASK_ID, Diffs.heex.index)
        runCurrent()

        assertEquals(1, files.asked.size)
        assertEquals(DiffPageContent.FILE, shown.screen)
    }

    @Test
    fun `another file of the review already open shows that file`() = runTest(main) {
        opened(index = Diffs.heex.index)

        opened(index = 3)

        assertEquals(3, state.shownFile?.index)
        assertEquals(listOf(Diffs.heex.index, 3), files.asked.map { target -> target.index })
    }

    @Test
    fun `the file opened keeps the page it was turned to`() = runTest(main) {
        opened(index = Diffs.heex.index)
        viewModel.next()
        runCurrent()

        opened(index = Diffs.heex.index)

        assertEquals(1, state.page)
    }

    @Test
    fun `a second holder keeps the files when the first leaves`() = runTest(main) {
        viewModel.enter(Reviews.TASK_ID)
        opened(index = Diffs.heex.index)
        viewModel.enter(Reviews.TASK_ID)

        viewModel.leave(Reviews.TASK_ID, changingConfigurations = false)
        runCurrent()

        assertEquals(Diffs.heex.index, state.shownFile?.index)
    }

    @Test
    fun `a holder that comes in the same frame keeps the files`() = runTest(main) {
        viewModel.enter(Reviews.TASK_ID)
        opened(index = Diffs.heex.index)

        viewModel.leave(Reviews.TASK_ID, changingConfigurations = false)
        viewModel.enter(Reviews.TASK_ID)
        runCurrent()

        assertEquals(Diffs.heex.index, state.shownFile?.index)
    }

    @Test
    fun `leaving another review's files keeps the ones shown`() = runTest(main) {
        opened(index = Diffs.heex.index)

        viewModel.leave(Reviews.TASK_ID + 1, changingConfigurations = false)
        runCurrent()

        assertEquals(Diffs.heex.index, state.shownFile?.index)
    }

    @Test
    fun `the review's own screen drops files only the workspace asked for`() = runTest(main) {
        viewModel.openBeside(Reviews.TASK_ID, Reviews.seatCount)
        runCurrent()

        viewModel.closeBeside()

        assertNull(state.taskId)
    }

    @Test
    fun `the review's own screen keeps the files the file screen opened`() = runTest(main) {
        opened(index = Diffs.heex.index)

        viewModel.closeBeside()

        assertEquals(Diffs.heex.index, state.shownFile?.index)
    }

    @Test
    fun `the review's own screen keeps files another screen still holds`() = runTest(main) {
        viewModel.enter(Reviews.TASK_ID)
        viewModel.openBeside(Reviews.TASK_ID, Reviews.seatCount)
        runCurrent()

        viewModel.closeBeside()

        assertEquals(Diffs.heex.index, state.shownFile?.index)
    }

    @Test
    fun `a review fetched again with no stored diff takes its files away`() = runTest(main) {
        opened(index = Diffs.heex.index)

        viewModel.openBeside(Reviews.TASK_ID, Reviews.noDiffs)

        assertNull(state.taskId)
    }

    @Test
    fun `a file the review no longer has leaves its other files beside the spec`() = runTest(main) {
        viewModel.openBeside(Reviews.TASK_ID, Reviews.seatCount)
        opened(index = 99)
        assertEquals(DiffScreenContent.GONE, state.screen)

        viewModel.openBeside(Reviews.TASK_ID, Reviews.seatCount)

        assertEquals(DiffScreenContent.FILES, state.screen)
        assertEquals(Diffs.heex.index, state.shownFile?.index)
    }

    @Test
    fun `the file screen's own read of the review never replaces the files beside the spec`() = runTest(main) {
        val gate = reviews.holdNext()
        opened(index = 3)
        viewModel.openBeside(Reviews.TASK_ID, Reviews.seatCount)
        runCurrent()

        gate.complete(FakeReviewSource.Answer.Shown(Reviews.seatCount.copy(filesVersion = "older"), NOW))
        runCurrent()

        assertEquals(Reviews.FILES_VERSION, state.filesVersion)
        assertEquals(3, state.shownFile?.index)
    }

    @Test
    fun `the bar stacks under 375 dp and at 200 percent text`() {
        assertEquals(DiffBarLayout.STACKED, DiffBarLayout.of(374f, 1f))
        assertEquals(DiffBarLayout.SIDE_BY_SIDE, DiffBarLayout.of(375f, 1.99f))
        assertEquals(DiffBarLayout.STACKED, DiffBarLayout.of(800f, 2f))
    }

    private fun TestScope.opened(index: Int) {
        viewModel.open(Reviews.TASK_ID, index)
        runCurrent()
    }
}
