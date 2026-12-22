package com.stridelikeaboss.app

import android.content.Context
import android.content.Intent
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.onLast
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeUp
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.core.designsystem.R as DesignR
import org.junit.After
import org.junit.Rule
import org.junit.Test

/**
 * Opens the fixtures' goal from its target on a device, with the
 * Accessibility Test Framework's checks on, which give a real verdict only
 * here. Internal because `MainActivity` is; the name stays without spaces,
 * which D8 rejects below API 30.
 */
@OptIn(ExperimentalTestApi::class)
internal class GoalTest {
    @get:Rule
    val compose = createEmptyComposeRule()

    private val context = ApplicationProvider.getApplicationContext<Context>()
    private var scenario: ActivityScenario<MainActivity>? = null

    @After
    fun closeTheApp() {
        scenario?.close()
    }

    private fun string(id: Int): String = context.getString(id)

    @Test
    fun goalOpensFromItsTargetAndItsTaskOpensOverIt() {
        compose.enableAccessibilityChecks()
        signIn()
        tap(string(DesignR.string.tab_agents))
        tap(string(DesignR.string.agents_side_targets))
        tap(TARGET)
        tap(GOAL)

        val title = isHeading() and hasText(GOAL)
        compose.waitUntilExactlyOneExists(hasText(context.getString(DesignR.string.goal_part_of, TARGET)), WAIT_MILLIS)
        compose.onNode(title).assertIsDisplayed()
        compose.waitUntilExactlyOneExists(hasText(IDENTIFIER), WAIT_MILLIS)
        // The checks run on an action, so this swipe is what reads the whole screen.
        compose.onNode(title).performTouchInput { swipeUp() }
        tap(TASK)
        val back = hasContentDescription(string(DesignR.string.shell_back))
        compose.waitUntilExactlyOneExists(back, WAIT_MILLIS)
        compose.onNode(back).performClick()
        compose.waitUntilExactlyOneExists(
            hasContentDescription(string(DesignR.string.shell_back_to_target)),
            WAIT_MILLIS
        )
    }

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

        /** The decisions waiting in the stub's fixtures, their at-risk target, its goal and the goal's task. */
        const val COUNT = 4
        const val TARGET = "1.0 launch"
        const val GOAL = "Ship the Stride app"
        const val IDENTIFIER = "G88"
        const val TASK = "Add the goals routes"
    }
}
