package com.stridelikeaboss.feature.review

import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.stridelikeaboss.core.data.Review
import com.stridelikeaboss.core.data.ReviewFileLoad
import com.stridelikeaboss.core.data.ReviewFileMove
import com.stridelikeaboss.core.data.ReviewFileSource
import com.stridelikeaboss.core.data.ReviewFileTarget
import com.stridelikeaboss.core.data.ReviewLoad
import com.stridelikeaboss.core.data.ReviewSource
import com.stridelikeaboss.core.data.ReviewedFile
import com.stridelikeaboss.core.data.ShownReviewFile
import dagger.Lazy
import dagger.hilt.android.lifecycle.HiltViewModel
import javax.inject.Inject
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.yield

/**
 * Holds the files the file screen pages through: the review's file list from
 * the cache or the server, and each page's diff from the server, else the
 * copy the cache kept. Only a page's latest request shows, and none from
 * before the screen last closed. The file a person chose comes back after the
 * app's process ended, through [saved].
 */
@HiltViewModel
public class DiffViewModel @Inject internal constructor(
    private val files: Lazy<ReviewFileSource>,
    private val reviews: Lazy<ReviewSource>,
    private val saved: SavedStateHandle = SavedStateHandle()
) : ViewModel() {
    private val state = MutableStateFlow(DiffUiState())
    internal val uiState: StateFlow<DiffUiState> = state.asStateFlow()

    /** The shown file's name, for the shell's top bar. */
    public val title: StateFlow<String?> =
        state.map { shown -> shown.title }.stateIn(viewModelScope, SharingStarted.Eagerly, null)

    /** Bumped by each request; [latest] keeps the newest one for each file, so only its answer shows. */
    private var request = 0
    private val latest = mutableMapOf<Int, Int>()

    /** The files being fetched, so a page that settles again asks for nothing twice. */
    private val loading = mutableSetOf<Int>()

    /** Bumped by [forget], so an answer that set out for a closed screen is dropped. */
    private var session = 0
    private var following: Job? = null
    private var starting: Job? = null
    private val holds = TaskHolds()

    /** The file the file screen opened on, shown once the review's files come; null while only the workspace asked. */
    private var opened: Int? = null

    /** The file chosen before the app's process ended, until its review's files come. */
    private var left: KeptFile? = KeptFile.read(saved)

    /** The version of the files [openBeside] last took, so a list that a 409 replaced never comes back. */
    private var handed: String? = null

    /** The review was decided: the server has dropped its files, so what shows is kept and no longer refreshed. */
    private var settled = false

    /** A screen of [taskId]'s files came. */
    internal fun enter(taskId: Int) {
        holds.enter(taskId)
    }

    /** Whether the person picked a file in [taskId]'s review: the one shown, or one an ended process left. */
    internal fun hasPicked(taskId: Int): Boolean =
        (state.value.taskId == taskId && state.value.chosen) || left?.taskId == taskId

    /** Shows file [index] of [taskId]'s review; the file already opened keeps the page it shows. */
    internal fun open(taskId: Int, index: Int) {
        if (follows(taskId)) {
            if (opened == index) return
            openOn(index)
            if (state.value.filesVersion != null) showOpened(index)
            return
        }
        val asked = begin(taskId)
        openOn(index)
        starting = viewModelScope.launch { start(asked, taskId) }
    }

    /** Another file than the one the app's process ended on is shown as asked. */
    private fun openOn(index: Int) {
        opened = index
        left = left?.takeIf { file -> file.opened == index }
    }

    /**
     * Shows [review]'s files beside its spec, the first one at first. A new
     * version of the files keeps the file shown, found by its path; a review
     * with no stored diff shows none.
     */
    internal fun openBeside(taskId: Int, review: Review) {
        if (review.files.none { file -> file.index != null }) {
            if (state.value.taskId == taskId) forget()
            return
        }
        if (!follows(taskId)) begin(taskId)
        if (settled) return
        state.update { current -> current.copy(reviewGone = false) }
        if (handed == review.filesVersion) return
        handed = review.filesVersion
        starting?.cancel()
        val shown = state.value
        if (shown.filesVersion != review.filesVersion) {
            latest.clear()
            loading.clear()
            showFiles(review.files, review.filesVersion)
            val same = state.value.placeOf(shown.shownFile?.path)
            val place = same ?: left?.shown?.let(state.value::placeOf) ?: opened?.let(state.value::placeOf)
            left = null
            // A file chosen before stays chosen; the first one stands in for a file that left the review.
            state.update { current ->
                current.copy(page = place ?: 0, chosen = if (same == null) place != null else shown.chosen)
            }
        }
        showPage(state.value.page)
    }

    /** Shows the file at [path], as a tapped row of the spec's file list asks. */
    internal fun showFile(path: String) {
        state.value.placeOf(path)?.let(::choose)
    }

    /** [taskId]'s review was decided: the file shown stays, though the server no longer has it. */
    internal fun settle(taskId: Int) {
        if (settled || !follows(taskId)) return
        settled = true
        following?.cancel()
        state.update { shown ->
            shown.copy(pages = shown.pages.mapValues { (_, page) -> if (page.content == null) page else page.kept() })
        }
    }

    /** The review's own screen shows: files that only the workspace asked for go when no screen holds them. */
    internal fun closeBeside() {
        val taskId = state.value.taskId ?: return
        if (opened == null && taskId !in holds) forget()
    }

    /**
     * A screen of [taskId]'s files went: they are forgotten, with a file an
     * ended process left, once the frame that took it is over, unless a new
     * configuration brings the screen back or another screen of them came.
     */
    internal fun leave(taskId: Int, changingConfigurations: Boolean) {
        holds.leave(taskId)
        release(taskId, changingConfigurations)
    }

    /** A screen of [taskId]'s review that held none of its files went: they go as [leave] has them go. */
    internal fun release(taskId: Int, changingConfigurations: Boolean) {
        if (changingConfigurations) return
        viewModelScope.launch {
            yield()
            val kept = state.value.taskId == taskId || left?.taskId == taskId
            if (kept && taskId !in holds) forget()
        }
    }

    /** Shows the next file, the first after the last. */
    internal fun next() {
        if (state.value.canPage) showPage(state.value.nextPage)
    }

    /** Shows the previous file, the last before the first. */
    internal fun previous() {
        if (state.value.canPage) showPage(state.value.previousPage)
    }

    /** Shows page [place], as a swipe settles on it, and fetches its file unless it shows already. */
    internal fun showPage(place: Int) {
        val shown = state.value
        if (place !in 0 until shown.pageCount) return
        state.update { current -> current.copy(page = place, chosen = current.chosen || place != current.page) }
        keep()
        val index = shown.openable[place].index ?: return
        val page = shown.pages[index]
        val wanted = page?.gone != true && (page?.content == null || (!settled && !page.isCurrent(shown.online)))
        if (wanted && index !in loading) {
            val asked = session
            viewModelScope.launch { load(asked, place) }
        }
    }

    /** Shows page [place], which the person asked for by its file. */
    private fun choose(place: Int) {
        state.update { current -> current.copy(chosen = true) }
        showPage(place)
    }

    /** Keeps the chosen file for after the app's process ended, or none while the first one stands in for it. */
    private fun keep() {
        val shown = state.value
        val index = shown.shownFile?.index
        if (shown.chosen && shown.taskId != null && index != null) {
            KeptFile(shown.taskId, opened, index).keep(saved)
        } else {
            KeptFile.clear(saved)
        }
    }

    /** Drops the files shown and the one kept, with any answer still on its way. */
    internal fun forget() {
        left = null
        KeptFile.clear(saved)
        session += 1
        request += 1
        latest.clear()
        loading.clear()
        following?.cancel()
        following = null
        starting?.cancel()
        starting = null
        opened = null
        handed = null
        settled = false
        state.value = DiffUiState()
    }

    private fun follows(taskId: Int): Boolean = following != null && state.value.taskId == taskId

    /** Follows the network for [taskId]'s files from an empty screen, and returns the session it began. */
    private fun begin(taskId: Int): Int {
        val chosen = left?.takeIf { file -> file.taskId == taskId }
        forget()
        left = chosen
        chosen?.keep(saved)
        state.value = DiffUiState(taskId = taskId)
        val asked = session
        following = viewModelScope.launch { follow(asked) }
        return asked
    }

    /** Reads the review's files, the cache's copy first, then fetches the file opened. */
    private suspend fun start(asked: Int, taskId: Int) {
        val saved = reviews.get().cached(taskId)
        val review = saved?.review ?: fetchReview(asked, taskId) ?: return
        if (asked != session) return
        showFiles(review.files, review.filesVersion)
        opened?.let(::showOpened)
    }

    /**
     * Shows file [index], which the file screen opened on, or the one turned
     * to from it before the app's process ended; one the review no longer has
     * is gone.
     */
    private fun showOpened(index: Int) {
        val place = left?.shown?.let(state.value::placeOf) ?: state.value.placeOf(index)
        left = null
        state.update { shown -> shown.copy(reviewGone = place == null) }
        place?.let(::choose)
    }

    private suspend fun fetchReview(asked: Int, taskId: Int): Review? {
        var fetched: Review? = null
        val result = reviews.get().load(taskId) { review, _ ->
            fetched = review
            asked == session
        }
        if (asked != session) return null
        when (result) {
            ReviewLoad.Loaded -> Unit
            ReviewLoad.Gone -> state.update { shown -> shown.copy(reviewGone = true) }
            is ReviewLoad.Failed -> state.update { shown -> shown.copy(reviewFailed = true) }
        }
        return fetched
    }

    private suspend fun load(asked: Int, place: Int) {
        val target = state.value.target(place) ?: return
        request += 1
        val started = request
        latest[target.index] = started
        loading += target.index
        val current = { asked == session && latest[target.index] == started }
        val result = files.get().load(target, current) { file ->
            val now = current()
            if (now) show(file)
            now
        }
        if (!current()) return
        loading -= target.index
        when (result) {
            ReviewFileLoad.Loaded -> Unit

            ReviewFileLoad.Gone -> mark(target.index) { page ->
                if (settled && page.content != null) page.kept() else page.copy(gone = true)
            }

            is ReviewFileLoad.Failed -> {
                result.moved?.let(::move)
                fail(asked, result.moved?.target ?: target)
            }
        }
    }

    /** A failure keeps what the page shows; with nothing shown, the cache's copy shows, marked offline. */
    private suspend fun fail(asked: Int, target: ReviewFileTarget) {
        mark(target.index) { page -> page.copy(lastLoadFailed = true) }
        if (state.value.pages[target.index]?.content != null) return
        val saved = files.get().cached(target) ?: return
        if (asked != session || state.value.filesVersion != target.filesVersion) return
        keep(saved.diff.index, DiffPage(DiffContent(saved.diff), saved.fetchedAt, lastLoadFailed = true))
    }

    private suspend fun follow(asked: Int) {
        files.get().online().collect { online ->
            if (asked != session) return@collect
            val cameBack = online && !state.value.online
            state.update { shown -> shown.copy(online = online) }
            if (cameBack) reload(asked)
        }
    }

    /** The network came back: the review's files if they never came, else the page shown. */
    private suspend fun reload(asked: Int) {
        val shown = state.value
        val taskId = shown.taskId ?: return
        if (shown.files.isEmpty() && shown.reviewFailed) {
            state.update { current -> current.copy(reviewFailed = false) }
            val review = fetchReview(asked, taskId) ?: return
            showFiles(review.files, review.filesVersion)
            opened?.let(::showOpened)
        } else if (shown.pageCount > 0) {
            load(asked, shown.page)
        }
    }

    private fun show(file: ShownReviewFile) {
        file.moved?.let(::move)
        keep(file.diff.index, DiffPage(DiffContent(file.diff), file.fetchedAt))
    }

    /** A 409 moved the file: the reloaded review's files replace the older version's, and the page follows the file. */
    private fun move(moved: ReviewFileMove) {
        showFiles(moved.files, moved.target.filesVersion)
        val place = state.value.placeOf(moved.target.index) ?: return
        state.update { shown -> shown.copy(page = place) }
        keep()
    }

    private fun showFiles(files: List<ReviewedFile>, filesVersion: String) {
        state.update { shown ->
            val changed = shown.filesVersion != filesVersion
            shown.copy(
                files = files.sortedBy { file -> !file.flagged },
                filesVersion = filesVersion,
                pages = if (changed) emptyMap() else shown.pages,
                reviewFailed = false
            )
        }
    }

    private fun keep(index: Int, page: DiffPage) {
        state.update { shown -> shown.copy(pages = shown.pages + (index to page)) }
    }

    private fun mark(index: Int, change: (DiffPage) -> DiffPage) {
        state.update { shown -> shown.copy(pages = shown.pages + (index to change(shown.pages[index] ?: DiffPage()))) }
    }
}
