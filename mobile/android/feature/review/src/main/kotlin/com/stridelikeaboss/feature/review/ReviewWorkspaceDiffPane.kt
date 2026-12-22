package com.stridelikeaboss.feature.review

import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import java.util.TimeZone
import kotlin.math.abs

/**
 * The files beside the spec: the file screen's pager with no buttons under
 * it, so a swipe or a row of the spec's file list turns the page. A new
 * review, or a new version of its files, starts a new pager, since a kept
 * one would first turn the new files to the old one's page.
 */
@Composable
internal fun FilePane(state: DiffUiState, actions: DiffActions, timeZone: TimeZone, bottomInset: Dp) {
    val padding = PaddingValues(top = 16.dp, bottom = 16.dp + bottomInset)
    key(state.taskId, state.filesVersion) { DiffPager(state, actions, timeZone, Dp.Unspecified, padding) }
}

/** The file under the spec in the narrow workspace's one scroll: only the one shown, since a pager needs a height. */
internal fun LazyListScope.fileBelow(state: DiffUiState, timeZone: TimeZone) {
    pageItems(state.page(state.page), timeZone)
}

/** Turns the file under the spec with a sideways drag that starts on it, never on the spec above it. */
internal fun Modifier.turnsFile(canPage: Boolean, list: LazyListState, onNext: () -> Unit, onPrevious: () -> Unit) =
    if (!canPage) {
        this
    } else {
        pointerInput(list, onNext, onPrevious) {
            var travelled = 0f
            var onFile = false
            detectHorizontalDragGestures(
                onDragStart = { start ->
                    travelled = 0f
                    onFile = start.y >= list.fileTop()
                },
                onDragEnd = {
                    if (onFile && abs(travelled) >= TURN_DISTANCE.toPx()) {
                        if (travelled < 0) onNext() else onPrevious()
                    }
                }
            ) { change, amount ->
                travelled += amount
                if (onFile) change.consume()
            }
        }
    }

/** Where the first item of the file shows in the list, or past its end while only the spec does. */
private fun LazyListState.fileTop(): Float {
    val file = layoutInfo.visibleItemsInfo.firstOrNull { item -> !item.key.toString().startsWith(SPEC_KEY) }
        ?: return Float.MAX_VALUE
    return (file.offset - layoutInfo.viewportStartOffset).toFloat()
}

/** What the keys of the spec's items start with, so none is a key of the file's. */
internal const val SPEC_KEY = "spec-"

private val TURN_DISTANCE = 56.dp
