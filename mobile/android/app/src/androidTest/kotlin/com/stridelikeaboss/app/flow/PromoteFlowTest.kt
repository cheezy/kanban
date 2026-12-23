package com.stridelikeaboss.app.flow

import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollToNode
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.R as DesignR
import org.junit.After
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Moves two Backlog tasks to Ready from the Boards tab, with their review asked for. */
@RunWith(AndroidJUnit4::class)
internal class PromoteFlowTest {
    @get:Rule
    val compose = createEmptyComposeRule()

    private val app = FlowApp(compose)
    private val list = hasTestTag("boards-list")
    private val bar = hasTestTag("boards-promote-bar")
    private val review = hasTestTag("boards-promote-review")

    @After
    fun closeTheApp() = app.close()

    @Test
    fun movesTwoTasksToReady() {
        app.signIn("allow")
        app.tap(app.button(DesignR.string.tab_boards))

        toggle(FIRST)
        toggle(SECOND)
        app.shows(bar)
        app.tap(review)
        compose.onNode(review).assertIsOn()
        app.tap(hasText(app.quantity(DesignR.plurals.boards_promote_move, 2)))

        app.shows(hasText(moved(), substring = true))
        app.hides(bar)
        box(FIRST).assertIsOff()
        box(SECOND).assertIsOff()
    }

    /** What the fixtures' answer reads as: one task moved, and the other was in Ready already. */
    private fun moved(): String = app.string(
        DesignR.string.boards_promote_moved_and_already,
        app.quantity(DesignR.plurals.boards_promote_moved, 1),
        app.quantity(DesignR.plurals.boards_promote_already, 1)
    )

    private fun toggle(task: String) {
        box(task).assertIsOff().performClick()
        box(task).assertIsOn()
    }

    /** The box that picks [task], scrolled into the list's view. */
    private fun box(task: String): SemanticsNodeInteraction {
        val box = hasContentDescription(app.string(DesignR.string.boards_promote_select, task))
        app.shows(list)
        compose.onNode(list).performScrollToNode(box)
        return compose.onNode(box)
    }

    private companion object {
        const val FIRST = "W2701"
        const val SECOND = "W2702"
    }
}
