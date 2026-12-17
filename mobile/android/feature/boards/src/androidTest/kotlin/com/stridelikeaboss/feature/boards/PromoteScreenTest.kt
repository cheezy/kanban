package com.stridelikeaboss.feature.boards

import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.lifecycle.SavedStateHandle
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.stridelikeaboss.core.data.Board
import com.stridelikeaboss.core.data.BoardCard
import com.stridelikeaboss.core.data.BoardColumn
import com.stridelikeaboss.core.data.BoardGroup
import com.stridelikeaboss.core.data.BoardLoad
import com.stridelikeaboss.core.data.BoardSource
import com.stridelikeaboss.core.data.CachedBoards
import com.stridelikeaboss.core.data.CachedColumn
import com.stridelikeaboss.core.data.ColumnLoad
import com.stridelikeaboss.core.data.ColumnPage
import com.stridelikeaboss.core.data.PromoteResult
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme
import dagger.Lazy
import java.time.Instant
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flowOf
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Picking two Backlog cards on a device and moving them to Ready, through the real view model. */
@RunWith(AndroidJUnit4::class)
class PromoteScreenTest {
    @get:Rule
    val compose = createComposeRule()

    private val source = MovingSource()

    @Before
    fun checks() {
        compose.enableAccessibilityChecks()
    }

    @Test
    fun movesTwoTasksToReady() {
        val viewModel = BoardsViewModel(Lazy { source }, SavedStateHandle())
        compose.setContent {
            StrideTheme { BoardsRoute(viewModel = viewModel, onOpenTask = {}) }
        }
        viewModel.start()

        compose.waitUntil(WAIT_MILLIS) { viewModel.uiState.value.page != null }
        compose.onNodeWithContentDescription(string(DesignR.string.boards_promote_select, "W2701")).performClick()
        compose.onNodeWithContentDescription(string(DesignR.string.boards_promote_select, "W2702")).performClick()
        compose.onNodeWithTag(BoardsTags.PROMOTE_REVIEW).performClick().assertIsOn()
        compose.onNodeWithTag(BoardsTags.PROMOTE_MOVE).performClick()

        compose.waitUntil(WAIT_MILLIS) { viewModel.uiState.value.notice != null }
        compose.onNodeWithText(plural(DesignR.plurals.boards_promote_moved, 2)).assertExists()
        compose.onNodeWithTag(BoardsTags.PROMOTE_BAR).assertDoesNotExist()
        compose.runOnIdle { assertEquals(listOf(Promoted(BOARD.id, listOf(2701, 2702), true)), source.promoted) }
    }

    private fun string(id: Int, vararg args: Any): String =
        InstrumentationRegistry.getInstrumentation().targetContext.getString(id, *args)

    private fun plural(id: Int, count: Int): String =
        InstrumentationRegistry.getInstrumentation().targetContext.resources.getQuantityString(id, count, count)

    private data class Promoted(val boardId: Int, val taskIds: List<Int>, val needsReview: Boolean)

    /** A source that answers at once: one board, three Backlog cards, and a promote that moves what it is asked to. */
    private class MovingSource : BoardSource {
        val promoted = mutableListOf<Promoted>()

        override suspend fun boards(show: (List<Board>, Instant) -> Boolean): BoardLoad {
            show(listOf(BOARD), NOW)
            return BoardLoad.Loaded
        }

        override suspend fun column(
            boardId: Int,
            column: BoardColumn,
            page: Int,
            show: (ColumnPage, Instant) -> Boolean
        ): ColumnLoad {
            show(ColumnPage(boardId, column, CARDS, emptyList(), page, CARDS.size, null), NOW)
            return ColumnLoad.Loaded
        }

        override suspend fun cachedBoards(): CachedBoards? = null

        override suspend fun cachedColumn(boardId: Int, column: BoardColumn): CachedColumn? = null

        override suspend fun promote(boardId: Int, taskIds: List<Int>, needsReview: Boolean): PromoteResult {
            promoted += Promoted(boardId, taskIds, needsReview)
            return PromoteResult.Moved(taskIds.size, 0)
        }

        override fun online(): Flow<Boolean> = flowOf(true)
    }

    private companion object {
        const val WAIT_MILLIS = 5_000L
        val NOW: Instant = Instant.parse("2026-11-21T10:05:00Z")
        val BOARD = Board(
            12,
            "Web app",
            false,
            BoardGroup.Personal,
            mapOf(BoardColumn.BACKLOG to 3, BoardColumn.READY to 0),
            idleAgents = 1
        )
        val CARDS = (2701..2703).map { id -> BoardCard(id, "W$id", "Card $id", "low", null, null, 1, 1, 0) }
    }
}
