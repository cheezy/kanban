package com.stridelikeaboss.app.flow

import android.content.Context
import android.content.Intent
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.junit4.ComposeTestRule
import androidx.compose.ui.test.performClick
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import com.stridelikeaboss.app.MainActivity
import com.stridelikeaboss.app.RAIL_TAG
import com.stridelikeaboss.app.scrollStackedReviewTo
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.core.designsystem.R as DesignR

/**
 * The installed debug app, signed in through a stub mode, as a gate flow
 * drives it: every wait ends on what shows, never on a time slept.
 */
@OptIn(ExperimentalTestApi::class)
internal class FlowApp(private val compose: ComposeTestRule) {
    private val context = ApplicationProvider.getApplicationContext<Context>()
    private var scenario: ActivityScenario<MainActivity>? = null

    /** Whether the shell has the rail, as a tablet's does and a phone's does not. */
    val hasRail: Boolean
        get() = compose.onAllNodes(hasTestTag(RAIL_TAG)).fetchSemanticsNodes().isNotEmpty()

    val approve = button(DesignR.string.review_approve)
    val requestChanges = button(DesignR.string.review_request_changes)
    val next = button(DesignR.string.review_next)
    val title = isHeading() and hasText(TITLE)

    /** The first review's row in the queue. */
    val firstRow = hasText(TITLE, substring = true) and hasClickAction()

    /** Signs in through the stub named [mode] and waits for Now's decisions. */
    fun signIn(mode: String) {
        val launch = Intent(context, MainActivity::class.java).putExtra(SignInViewModel.STUB_EXTRA, mode)
        scenario = ActivityScenario.launch(launch)
        tap(button(DesignR.string.sign_in_action))
        val waiting = context.resources.getQuantityString(DesignR.plurals.goal_waiting_on_you, WAITING, WAITING)
        shows(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, waiting))
    }

    /** Opens the first review of the queue and waits for the whole of it. */
    fun openFirstReview() {
        tap(button(DesignR.string.tab_review))
        tap(firstRow)
        shows(hasText(SUMMARY))
    }

    /** The decision button [control], scrolled to where a foldable stacks the review. */
    fun decision(control: SemanticsMatcher): SemanticsNodeInteraction {
        compose.scrollStackedReviewTo(control)
        shows(control)
        return compose.onNode(control)
    }

    fun string(id: Int, vararg values: Any): String = context.getString(id, *values)

    fun quantity(id: Int, count: Int): String = context.resources.getQuantityString(id, count, count)

    fun button(id: Int): SemanticsMatcher = hasText(string(id)) and hasClickAction()

    fun tap(control: SemanticsMatcher) {
        shows(control)
        compose.onNode(control).performClick()
    }

    fun shows(node: SemanticsMatcher) = compose.waitUntilExactlyOneExists(node, WAIT_MILLIS)

    fun hides(node: SemanticsMatcher) = compose.waitUntilDoesNotExist(node, WAIT_MILLIS)

    fun close() {
        scenario?.close()
    }

    private companion object {
        const val WAIT_MILLIS = 15_000L

        /** The decisions waiting in the stub's fixtures, and its first review's texts. */
        const val WAITING = 4
        const val TITLE = "Add a sign-in screen"
        const val SUMMARY = "Adds the sign-in screen and its view model, with tests for both themes."
    }
}
