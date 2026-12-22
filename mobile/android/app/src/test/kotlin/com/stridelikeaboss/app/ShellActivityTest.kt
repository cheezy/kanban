package com.stridelikeaboss.app

import android.app.Application
import android.content.Intent
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasScrollToNodeAction
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.isSelected
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.onLast
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performTextReplacement
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.app.auth.installBrowser
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.core.designsystem.R as DesignR
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * The shell in the running app, signed in through the debug build's stub,
 * whose server is the shared fixtures: it opens on Now with the fixtures'
 * count, and a new configuration (a rotation, a fold, a resized window) keeps
 * the selected destination and an open sheet, which the shell's view model
 * holds, and what was typed in the sheet, which New task's view model holds.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h914dp-xxhdpi")
class ShellActivityTest {
    @get:Rule
    val compose = createEmptyComposeRule()

    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val now = app.getString(DesignR.string.tab_now)
    private val review = app.getString(DesignR.string.tab_review)
    private val newTask = app.getString(DesignR.string.shell_new_task)
    private val titleLabel = app.getString(DesignR.string.capture_title)
    private val boards = app.getString(DesignR.string.tab_boards)
    private val back = app.getString(DesignR.string.shell_back)
    private val backToTargets = app.getString(DesignR.string.shell_back_to_targets)
    private val backToTarget = app.getString(DesignR.string.shell_back_to_target)
    private val partOfTarget = app.getString(DesignR.string.goal_part_of, TARGET)
    private val riskHeading = app.getString(DesignR.string.target_risk_heading)
    private val openOnWeb = app.getString(DesignR.string.now_open_on_web)
    private val goalsFilters = app.getString(DesignR.string.goals_filter_label)
    private val readyBoard = app.getString(DesignR.string.now_ready_empty_board, BOARD).uppercase(Locale.ENGLISH)
    private val waiting = app.resources.getQuantityString(DesignR.plurals.goal_waiting_on_you, COUNT, COUNT)

    @Test
    fun `signing in opens the shell on Now with the decisions waiting on its badge`() {
        signIn().use {
            compose.onNode(hasText(now) and hasClickAction())
                .assertIsSelected()
                .assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, waiting))
        }
    }

    @Test
    fun `a Review card on Now opens its review in place of the bar, as AndroidReview draws it`() {
        signIn().use {
            compose.waitUntilExactlyOneExists(hasText(REVIEW_TITLE), WAIT_MILLIS)

            compose.onNodeWithText(REVIEW_TITLE, useUnmergedTree = true).performScrollTo().performClick()

            compose.waitUntilExactlyOneExists(hasContentDescription(back), WAIT_MILLIS)
            compose.waitUntilDoesNotExist(hasText(now) and hasClickAction(), WAIT_MILLIS)
        }
    }

    @Test
    fun `a Ready card on Now opens its board`() {
        signIn().use {
            val ready = hasClickAction() and hasText(readyBoard)
            compose.waitUntilExactlyOneExists(hasText(REVIEW_TITLE), WAIT_MILLIS)

            // The list composes only the cards in view; the Ready card is the last.
            compose.onNode(hasScrollToNodeAction()).performScrollToNode(ready)
            compose.onNode(ready).performClick()

            compose.waitUntilExactlyOneExists(hasText(boards) and hasClickAction() and isSelected(), WAIT_MILLIS)
        }
    }

    @Test
    fun `a target opens from the Targets side with its risk, and its top bar opens it on the web`() {
        app.installBrowser("org.example.browser", customTabs = true)
        signIn().use {
            openTarget()

            compose.waitUntilExactlyOneExists(hasText(riskHeading), WAIT_MILLIS)
            compose.onNode(hasContentDescription(openOnWeb)).performClick()
            compose.waitForIdle()

            val started = shadowOf(app).nextStartedActivity
            assertEquals("${BuildConfig.STRIDE_SERVER_URL}/targets/$TARGET_ID?web=1", started.dataString)
        }
    }

    @Test
    fun `a new configuration keeps the target open`() {
        signIn().use { scenario ->
            openTarget()
            compose.waitUntilExactlyOneExists(hasText(riskHeading), WAIT_MILLIS)

            scenario.recreate()

            compose.waitUntilExactlyOneExists(hasText(riskHeading), WAIT_MILLIS)
        }
    }

    @Test
    fun `Show Goals leaves a target for the Goals side of Agents`() {
        signIn().use { scenario ->
            openTarget()
            compose.waitUntilExactlyOneExists(hasText(riskHeading), WAIT_MILLIS)

            scenario.onActivity { activity -> activity.targetNavigator.showGoals() }

            compose.waitUntilExactlyOneExists(hasContentDescription(goalsFilters), WAIT_MILLIS)
            compose.waitUntilDoesNotExist(hasContentDescription(backToTargets), WAIT_MILLIS)
        }
    }

    @Test
    fun `a target's goal opens titled with its identifier, and its task opens read-only over it`() {
        signIn().use {
            openGoal()
            compose.waitUntilExactlyOneExists(hasText(GOAL_IDENTIFIER), WAIT_MILLIS)

            compose.onNode(hasText(GOAL_TASK) and hasClickAction()).performClick()

            compose.waitUntilExactlyOneExists(hasContentDescription(back), WAIT_MILLIS)
            compose.waitUntilDoesNotExist(hasText(partOfTarget), WAIT_MILLIS)
        }
    }

    @Test
    fun `a goal's review opens over the goal, and back returns to it`() {
        signIn().use { scenario ->
            openGoal()

            scenario.onActivity { activity -> activity.goalNavigator.openReview(REVIEW_TASK) }
            compose.waitUntilExactlyOneExists(hasContentDescription(back), WAIT_MILLIS)
            compose.waitUntilDoesNotExist(hasText(partOfTarget), WAIT_MILLIS)

            compose.onNode(hasContentDescription(back)).performClick()
            compose.waitUntilExactlyOneExists(hasText(partOfTarget), WAIT_MILLIS)
        }
    }

    @Test
    fun `Show Goals leaves a goal for the Goals side of Agents`() {
        signIn().use { scenario ->
            openGoal()

            scenario.onActivity { activity -> activity.goalNavigator.showGoals() }

            compose.waitUntilExactlyOneExists(hasContentDescription(goalsFilters), WAIT_MILLIS)
            compose.waitUntilDoesNotExist(hasContentDescription(backToTarget), WAIT_MILLIS)
        }
    }

    @Test
    fun `a goal on the Goals side opens its Goal screen, and back returns to the list`() {
        signIn().use {
            tapOnAgents(DesignR.string.agents_side_goals)
            compose.waitUntilExactlyOneExists(hasContentDescription(goalsFilters), WAIT_MILLIS)
            val row = hasText(GOAL) and hasClickAction()
            compose.waitUntilExactlyOneExists(row, WAIT_MILLIS)

            compose.onNode(row).performClick()

            compose.waitUntilExactlyOneExists(hasText(partOfTarget), WAIT_MILLIS)
            compose.onNode(hasContentDescription(back)).performClick()
            compose.waitUntilExactlyOneExists(hasContentDescription(goalsFilters), WAIT_MILLIS)
        }
    }

    @Test
    fun `a new configuration keeps the goal open`() {
        signIn().use { scenario ->
            openGoal()

            scenario.recreate()

            compose.waitUntilExactlyOneExists(hasText(partOfTarget), WAIT_MILLIS)
            compose.waitUntilExactlyOneExists(hasText(GOAL_IDENTIFIER), WAIT_MILLIS)
        }
    }

    /** Opens the at-risk target's one goal. */
    private fun openGoal() {
        openTarget()
        val row = hasText(GOAL) and hasClickAction()
        compose.waitUntilAtLeastOneExists(row, WAIT_MILLIS)
        compose.onAllNodes(row).onLast().performScrollTo().performClick()
        compose.waitUntilExactlyOneExists(hasContentDescription(backToTarget), WAIT_MILLIS)
        compose.waitUntilExactlyOneExists(hasText(partOfTarget), WAIT_MILLIS)
    }

    /** Opens the fixtures' at-risk target from the Agents board's Targets side. */
    private fun openTarget() {
        tapOnAgents(DesignR.string.agents_side_targets)
        val row = hasText(TARGET) and hasClickAction()
        compose.waitUntilExactlyOneExists(row, WAIT_MILLIS)
        compose.onNode(row).performClick()
        compose.waitUntilExactlyOneExists(hasContentDescription(backToTargets), WAIT_MILLIS)
    }

    /** Opens the Agents tab on one [side] of its switch. */
    private fun tapOnAgents(side: Int) {
        compose.onNode(hasText(app.getString(DesignR.string.tab_agents)) and hasClickAction()).performClick()
        val chip = hasText(app.getString(side)) and hasClickAction()
        compose.waitUntilExactlyOneExists(chip, WAIT_MILLIS)
        compose.onNode(chip).performClick()
    }

    @Test
    fun `a new configuration keeps the selected destination`() {
        signIn().use { scenario ->
            compose.onNode(hasText(review) and hasClickAction()).performClick()

            scenario.recreate()

            compose.waitUntilExactlyOneExists(hasText(review) and hasClickAction(), WAIT_MILLIS)
            compose.onNode(hasText(review) and hasClickAction()).assertIsSelected()
        }
    }

    @Test
    fun `a new configuration keeps the New task sheet open with what was typed in it`() {
        signIn().use { scenario ->
            compose.onNode(hasText(newTask) and hasClickAction()).performClick()
            compose.waitUntilExactlyOneExists(isHeading() and hasText(newTask), WAIT_MILLIS)
            compose.onNode(hasSetTextAction() and hasText(titleLabel)).performTextReplacement(TYPED)

            scenario.recreate()

            compose.waitUntilExactlyOneExists(isHeading() and hasText(newTask), WAIT_MILLIS)
            compose.onNode(hasSetTextAction() and hasText(titleLabel)).assert(hasText(TYPED))
        }
    }

    /** Launches the app signed out, presses Sign in and waits for the shell's summary. */
    private fun signIn(): ActivityScenario<MainActivity> {
        val launch = Intent(app, MainActivity::class.java).putExtra(SignInViewModel.STUB_EXTRA, "allow")
        val scenario = ActivityScenario.launch<MainActivity>(launch)
        val signIn = app.getString(DesignR.string.sign_in_action)
        compose.waitUntilExactlyOneExists(hasText(signIn), WAIT_MILLIS)
        compose.onNodeWithText(signIn).performScrollTo().performClick()
        compose.waitUntilExactlyOneExists(
            hasText(now) and SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, waiting),
            WAIT_MILLIS
        )
        return scenario
    }

    private companion object {
        const val WAIT_MILLIS = 5_000L
        const val TYPED = "Rotate the keys"

        /** The decisions waiting in the stub's fixtures. */
        const val COUNT = 4

        /** The stub's Review card and the board its Ready card names. */
        const val REVIEW_TITLE = "Add a sign-in screen"
        const val BOARD = "Stride Development"

        /** The fixtures' at-risk target. */
        const val TARGET = "1.0 launch"
        const val TARGET_ID = 3

        /** That target's goal, its one task, and a task whose review the fixtures hold. */
        const val GOAL = "Ship the Stride app"
        const val GOAL_IDENTIFIER = "G88"
        const val GOAL_TASK = "Add the goals routes"
        const val REVIEW_TASK = 2701
    }
}
