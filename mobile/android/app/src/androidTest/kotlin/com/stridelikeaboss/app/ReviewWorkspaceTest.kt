package com.stridelikeaboss.app

import android.content.Context
import android.content.Intent
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.isSelected
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.core.designsystem.R as DesignR
import org.junit.After
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test

/**
 * Approves the stub's large change beside the queue on a tablet, with the
 * Accessibility Test Framework's checks on. A phone shows no workspace, so
 * the test ends there without a verdict.
 */
@OptIn(ExperimentalTestApi::class)
internal class ReviewWorkspaceTest {
    @get:Rule
    val compose = createEmptyComposeRule()

    private val context = ApplicationProvider.getApplicationContext<Context>()
    private var scenario: ActivityScenario<MainActivity>? = null

    @After
    fun closeTheApp() {
        scenario?.close()
    }

    @Test
    fun approvesALargeChangeOnATablet() {
        compose.enableAccessibilityChecks()
        signIn()
        assumeTrue(compose.onAllNodes(hasTestTag(RAIL_TAG)).fetchSemanticsNodes().isNotEmpty())

        tap(hasText(string(DesignR.string.tab_review)))
        shows(hasText(string(DesignR.string.review_queue_approve_here), substring = true))
        tap(row)
        shows(row and isSelected())
        shows(hasText(SUMMARY))
        compose.scrollStackedReviewTo(hasText(FIRST_FILE, substring = true) and !hasClickAction())
        shows(hasText(FIRST_FILE, substring = true) and !hasClickAction())
        compose.onAllNodes(hasText(string(DesignR.string.review_large_hint))).assertCountEquals(0)

        val approve = hasText(string(DesignR.string.review_approve)) and hasClickAction()
        compose.scrollStackedReviewTo(approve)
        shows(approve)
        compose.onNode(approve).assertIsEnabled().performClick()

        shows(hasText(string(DesignR.string.review_next)) and hasClickAction())
        shows(isHeading() and hasText(TITLE))
        compose.onAllNodes(approve).assertCountEquals(0)
    }

    private val row = hasText(TITLE, substring = true) and hasClickAction()

    private fun string(id: Int): String = context.getString(id)

    private fun signIn() {
        val launch = Intent(context, MainActivity::class.java).putExtra(SignInViewModel.STUB_EXTRA, "large")
        scenario = ActivityScenario.launch(launch)
        shows(hasText(string(DesignR.string.sign_in_action)))
        compose.onNodeWithText(string(DesignR.string.sign_in_action)).performClick()
        val waiting = context.resources.getQuantityString(DesignR.plurals.goal_waiting_on_you, COUNT, COUNT)
        shows(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, waiting))
    }

    private fun tap(control: SemanticsMatcher) {
        shows(control and hasClickAction())
        compose.onNode(control and hasClickAction()).performClick()
    }

    private fun shows(node: SemanticsMatcher) = compose.waitUntilExactlyOneExists(node, WAIT_MILLIS)

    private companion object {
        const val WAIT_MILLIS = 10_000L

        /** The decisions waiting in the stub's fixtures, and the large change's texts. */
        const val COUNT = 4
        const val TITLE = "Add a sign-in screen"
        const val SUMMARY = "Adds the sign-in screen and its view model, with tests for both themes."
        const val FIRST_FILE = "lib/example/part_1.ex"
    }
}
