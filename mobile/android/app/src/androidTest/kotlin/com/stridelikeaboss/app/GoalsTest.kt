package com.stridelikeaboss.app

import android.content.Context
import android.content.Intent
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.onLast
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.core.designsystem.R as DesignR
import org.junit.After
import org.junit.Rule
import org.junit.Test

/**
 * Filters the fixtures' goals and opens one on a device, with the
 * Accessibility Test Framework's checks on, which give a real verdict only
 * here. Internal because `MainActivity` is; the name stays without spaces,
 * which D8 rejects below API 30.
 */
@OptIn(ExperimentalTestApi::class)
internal class GoalsTest {
    @get:Rule
    val compose = createEmptyComposeRule()

    private val context = ApplicationProvider.getApplicationContext<Context>()
    private var scenario: ActivityScenario<MainActivity>? = null

    @After
    fun closeTheApp() {
        scenario?.close()
    }

    @Test
    fun aFilterIsChosenAndItsGoalOpens() {
        compose.enableAccessibilityChecks()
        signIn()
        tap(string(DesignR.string.tab_agents))
        tap(string(DesignR.string.agents_side_goals))
        compose.waitUntilExactlyOneExists(
            hasContentDescription(string(DesignR.string.goals_filter_label)),
            WAIT_MILLIS
        )

        val noTarget = hasText(string(DesignR.string.goals_no_target)) and hasClickAction()
        compose.onNode(noTarget).performClick()
        compose.waitForIdle()
        compose.onNode(noTarget).assertIsSelected().assertIsDisplayed()

        tap(GOAL)
        // The goal's bar; beside the rail its row shows the identifier too.
        compose.waitUntilExactlyOneExists(isHeading() and hasText(IDENTIFIER), WAIT_MILLIS)
        compose.waitUntilExactlyOneExists(
            hasText(context.getString(DesignR.string.goal_part_of, TARGET)),
            WAIT_MILLIS
        )
    }

    private fun string(id: Int): String = context.getString(id)

    private fun signIn() {
        val launch = Intent(context, MainActivity::class.java).putExtra(SignInViewModel.STUB_EXTRA, "allow")
        scenario = ActivityScenario.launch(launch)
        compose.waitUntilExactlyOneExists(hasText(string(DesignR.string.sign_in_action)), WAIT_MILLIS)
        compose.onNodeWithText(string(DesignR.string.sign_in_action)).performClick()
        val waiting = context.resources.getQuantityString(DesignR.plurals.goal_waiting_on_you, COUNT, COUNT)
        compose.waitUntilExactlyOneExists(
            SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, waiting),
            WAIT_MILLIS
        )
    }

    private fun tap(name: String) {
        val control = hasText(name) and hasClickAction()
        compose.waitUntilAtLeastOneExists(control, WAIT_MILLIS)
        compose.onAllNodes(control).onLast().performClick()
    }

    private companion object {
        const val WAIT_MILLIS = 10_000L

        /** The decisions waiting in the stub's fixtures, their one goal and its target. */
        const val COUNT = 4
        const val GOAL = "Ship the Stride app"
        const val IDENTIFIER = "G88"
        const val TARGET = "1.0 launch"
    }
}
