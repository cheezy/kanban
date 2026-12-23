package com.stridelikeaboss.app

import android.content.Context
import android.content.Intent
import android.view.KeyEvent
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.isSelected
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.performClick
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.platform.app.InstrumentationRegistry
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.core.designsystem.R as DesignR
import org.junit.After
import org.junit.Assume.assumeFalse
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test

/**
 * The review's shortcuts through the device's own key input, as a hardware
 * keyboard sends them, on the workspace of a tablet and the screens of a phone.
 */
@OptIn(ExperimentalTestApi::class)
internal class KeyboardShortcutTest {
    @get:Rule
    val compose = createEmptyComposeRule()

    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = ApplicationProvider.getApplicationContext<Context>()
    private var scenario: ActivityScenario<MainActivity>? = null

    @Before
    fun openTheFirstReview() {
        compose.enableAccessibilityChecks()
        val launch = Intent(context, MainActivity::class.java).putExtra(SignInViewModel.STUB_EXTRA, "allow")
        scenario = ActivityScenario.launch(launch)
        tap(hasText(string(DesignR.string.sign_in_action)))
        val waiting = context.resources.getQuantityString(DesignR.plurals.goal_waiting_on_you, COUNT, COUNT)
        shows(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, waiting))
        tap(hasText(string(DesignR.string.tab_review)))
        tap(hasText(TITLE, substring = true))
        shows(hasText(SUMMARY))
    }

    @After
    fun closeTheApp() {
        scenario?.close()
    }

    @Test
    fun fMovesToTheNextFile() {
        if (!onATablet()) tap(hasContentDescription(FIRST_FILE, substring = true))
        compose.scrollStackedReviewTo(hasText("1 of 3"))
        shows(hasText("1 of 3"))

        press(KeyEvent.KEYCODE_F)

        shows(hasText("2 of 3"))
        compose.onNode(hasText("2 of 3")).assertIsDisplayed()
    }

    @Test
    fun rOpensRequestChanges() {
        press(KeyEvent.KEYCODE_R)

        shows(hasSetTextAction() and hasText(string(DesignR.string.review_changes_field)))
    }

    @Test
    fun jPicksTheNextReviewOnATablet() {
        assumeTrue(onATablet())

        press(KeyEvent.KEYCODE_J)

        shows(hasText(SECOND_IDENTIFIER, substring = true) and isSelected())
    }

    @Test
    fun shortcutsWorkOnThePhoneReviewScreen() {
        assumeFalse(onATablet())

        press(KeyEvent.KEYCODE_J)
        shows(hasText(SUMMARY))
        press(KeyEvent.KEYCODE_A)

        shows(hasText(string(DesignR.string.review_next)) and hasClickAction())
        shows(isHeading() and hasText(TITLE))
        compose.onAllNodes(hasText(string(DesignR.string.review_approve)) and hasClickAction()).assertCountEquals(0)
    }

    private fun onATablet(): Boolean = compose.onAllNodes(hasTestTag(RAIL_TAG)).fetchSemanticsNodes().isNotEmpty()

    private fun press(keyCode: Int) {
        compose.waitForIdle()
        instrumentation.sendKeyDownUpSync(keyCode)
        compose.waitForIdle()
    }

    private fun string(id: Int): String = context.getString(id)

    private fun tap(control: SemanticsMatcher) {
        shows(control and hasClickAction())
        compose.onNode(control and hasClickAction()).performClick()
    }

    private fun shows(node: SemanticsMatcher) = compose.waitUntilExactlyOneExists(node, WAIT_MILLIS)

    private companion object {
        const val WAIT_MILLIS = 10_000L

        /** The stub's fixtures: the decisions waiting, the first review and its first file, and the second review. */
        const val COUNT = 4
        const val TITLE = "Add a sign-in screen"
        const val SUMMARY = "Adds the sign-in screen and its view model, with tests for both themes."
        const val FIRST_FILE = "SignInView.swift"
        const val SECOND_IDENTIFIER = "W118"
    }
}
