package com.stridelikeaboss.feature.review

import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.data.ReviewFileTarget
import com.stridelikeaboss.core.data.ReviewedFile
import com.stridelikeaboss.core.designsystem.R as DesignR
import java.text.NumberFormat
import java.time.Instant
import java.util.Locale

/**
 * What the file screen shows of one review's files: the files the server
 * stored a diff for page in the Review screen's order, flagged first, and
 * each page shows its own file once it is fetched or kept.
 */
@Immutable
internal data class DiffUiState(
    val taskId: Int? = null,
    /** The review's files in the Review screen's order, the ones with no stored diff too. */
    val files: List<ReviewedFile> = emptyList(),
    val filesVersion: String? = null,
    /** The page shown, a place in [openable]. */
    val page: Int = 0,
    /** The person picked or turned to the file shown, against the first one the workspace opens on. */
    val chosen: Boolean = false,
    val pages: Map<Int, DiffPage> = emptyMap(),
    val online: Boolean = true,
    /** The review could not be read, from the server or the cache. */
    val reviewFailed: Boolean = false,
    /** The review, or the file opened, is no longer the person's to review. */
    val reviewGone: Boolean = false
) {
    /** The files that page: those the server stored a diff for. */
    val openable: List<ReviewedFile> = files.filter { file -> file.index != null }

    val pageCount: Int get() = openable.size

    /** Previous and Next work only with more than one file to page through. */
    val canPage: Boolean get() = pageCount > 1

    val screen: DiffScreenContent
        get() = when {
            reviewGone -> DiffScreenContent.GONE
            openable.isNotEmpty() -> DiffScreenContent.FILES
            reviewFailed -> DiffScreenContent.NOTHING_SAVED
            else -> DiffScreenContent.LOADING
        }

    /** The file on the page shown, or null before the review's files are known. */
    val shownFile: ReviewedFile? get() = openable.getOrNull(page)

    /** The top bar's title: the shown file's name. */
    val title: String? get() = shownFile?.path?.substringAfterLast('/')

    /** The page of the file the server stored as [index], or null when none pages. */
    fun placeOf(index: Int): Int? = openable.indexOfFirst { file -> file.index == index }.takeIf { place -> place >= 0 }

    /** The page of the file at [path], or null when none pages. */
    fun placeOf(path: String?): Int? =
        openable.indexOfFirst { file -> file.path == path }.takeIf { place -> place >= 0 }

    /** What page [place] shows. */
    fun page(place: Int): DiffPageUi {
        val file = openable[place]
        val shown = pages[file.index]
        return DiffPageUi(
            key = file.index ?: place,
            screen = shown.screen(online),
            content = shown?.content,
            offlineSince = shown?.fetchedAt.takeIf { shown?.isCurrent(online) == false },
            position = files.indexOf(file) + 1,
            count = files.size
        )
    }

    /** What the screen asks the server for to show the file on page [place]. */
    fun target(place: Int): ReviewFileTarget? {
        val taskId = taskId ?: return null
        val version = filesVersion ?: return null
        val file = openable.getOrNull(place) ?: return null
        val index = file.index ?: return null
        return ReviewFileTarget(taskId, index, version, file.path)
    }

    /** The page after [page], from the last back to the first. */
    val nextPage: Int get() = if (pageCount == 0) 0 else (page + 1) % pageCount

    /** The page before [page], from the first round to the last. */
    val previousPage: Int get() = if (pageCount == 0) 0 else (page - 1 + pageCount) % pageCount
}

/** What fills the screen under the top bar. */
internal enum class DiffScreenContent {
    LOADING,

    /** Offline, with no copy of this review's files on the device. */
    NOTHING_SAVED,

    /** The review, or the file, left the person's hands. */
    GONE,
    FILES
}

/** What fills one page. */
internal enum class DiffPageContent {
    LOADING,
    NOTHING_SAVED,
    GONE,
    FILE
}

/** One file as fetched, or kept by the cache, and how its last load ended. */
@Immutable
internal data class DiffPage(
    val content: DiffContent? = null,
    val fetchedAt: Instant? = null,
    val lastLoadFailed: Boolean = false,
    val gone: Boolean = false
) {
    /** The copy shown is as the server sent it last, not an older one kept for offline. */
    fun isCurrent(online: Boolean): Boolean = online && !lastLoadFailed

    /** The copy shown once its review was decided: what the server says of it since no longer counts. */
    fun kept(): DiffPage = copy(gone = false)
}

private fun DiffPage?.screen(online: Boolean): DiffPageContent = when {
    this == null -> DiffPageContent.LOADING
    gone -> DiffPageContent.GONE
    content != null -> DiffPageContent.FILE
    !isCurrent(online) -> DiffPageContent.NOTHING_SAVED
    else -> DiffPageContent.LOADING
}

/** One page as the pager draws it; [position] is the file's place among all the review's files. */
@Immutable
internal data class DiffPageUi(
    val key: Int,
    val screen: DiffPageContent,
    val content: DiffContent?,
    val offlineSince: Instant?,
    val position: Int,
    val count: Int
) {
    /** "2 of 6", the place in the locale's digits. */
    fun positionText(locale: Locale): ReviewText = ReviewText(
        DesignR.string.diff_position,
        listOf(NumberFormat.getIntegerInstance(locale).format(position), count)
    )
}

/** How the action bar lays out its three buttons: in a row, or stacked when narrow or at the largest text. */
internal enum class DiffBarLayout {
    SIDE_BY_SIDE,
    STACKED;

    companion object {
        private const val NARROW_WIDTH_DP = 375f
        private const val LARGEST_SCALE = 2f

        fun of(widthDp: Float, fontScale: Float): DiffBarLayout =
            if (widthDp < NARROW_WIDTH_DP || fontScale >= LARGEST_SCALE) STACKED else SIDE_BY_SIDE
    }
}
