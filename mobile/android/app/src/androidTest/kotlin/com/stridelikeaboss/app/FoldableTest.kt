package com.stridelikeaboss.app

import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.os.ParcelFileDescriptor
import android.os.PowerManager
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.hasAnyDescendant
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasScrollToNodeAction
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.isSelected
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performTextReplacement
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.platform.app.InstrumentationRegistry
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.core.designsystem.R as DesignR
import org.junit.After
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test

/**
 * Folds and unfolds a real foldable around the app, with the Accessibility
 * Test Framework's checks on. A phone or a tablet has no such states, so
 * there each test ends without a verdict.
 */
@OptIn(ExperimentalTestApi::class)
internal class FoldableTest {
    @get:Rule
    val compose = createEmptyComposeRule()

    private val automation = InstrumentationRegistry.getInstrumentation().uiAutomation
    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val power = context.getSystemService(PowerManager::class.java)
    private val keyguard = context.getSystemService(KeyguardManager::class.java)
    private var scenario: ActivityScenario<MainActivity>? = null
    private var states = emptyMap<String, String>()

    @Before
    fun unfold() {
        states = STATE.findAll(shell("cmd device_state print-states")).associate { state ->
            state.groupValues[2] to state.groupValues[1]
        }
        assumeTrue(states.keys.containsAll(listOf(CLOSED, OPENED)))
        compose.enableAccessibilityChecks()
        enter(OPENED)
    }

    @After
    fun putBack() {
        scenario?.close()
        if (states.isEmpty()) return
        shell("cmd device_state state reset")
        unlock()
    }

    @Test
    fun theOuterDisplayUsesTheBottomBarAndTheInnerDisplayTheRail() {
        signIn()
        shows(rail)

        fold(CLOSED)
        hides(rail)
        shows(tab(DesignR.string.tab_review))

        fold(OPENED)
        shows(rail)
        shows(tab(DesignR.string.tab_review))

        if (HALF_OPENED in states) fold(HALF_OPENED)
        shows(rail)
    }

    @Test
    fun aFoldAndUnfoldKeepTheOpenDraftSheetAndDiffPage() {
        signIn()
        tap(tab(DesignR.string.tab_review))
        tap(reviewRow)
        shows(hasText(SUMMARY))
        scrollReviewTo(fileRow)
        tap(fileRow)
        scrollReviewTo(fileRow and isSelected())

        fold(CLOSED)
        shows(isHeading() and hasText(FILE))
        hides(reviewRow)

        fold(OPENED)
        shows(reviewRow and isSelected())
        scrollReviewTo(fileRow and isSelected())

        scrollReviewTo(requestChanges)
        tap(requestChanges)
        shows(notes)
        compose.onNode(notes).performTextReplacement(TYPED)

        fold(CLOSED)
        keepsNotes()

        fold(OPENED)
        keepsNotes()
        tap(hasText(string(DesignR.string.now_reply_cancel)))
        hides(notes)
        scrollReviewTo(fileRow and isSelected())
    }

    @Test
    fun unfoldingWithNothingPickedShowsThePickPrompt() {
        signIn()
        fold(CLOSED)
        tap(tab(DesignR.string.tab_review))
        shows(reviewRow)

        fold(OPENED)

        shows(hasText(string(DesignR.string.review_workspace_pick)))
        shows(reviewRow)
    }

    private val rail = hasTestTag(RAIL_TAG)
    private val reviewRow = hasText(TITLE, substring = true) and hasClickAction()
    private val fileRow = hasContentDescription(FILE, substring = true) and hasClickAction()
    private val requestChanges = hasText(string(DesignR.string.review_request_changes)) and hasClickAction()
    private val notes = hasSetTextAction() and hasText(string(DesignR.string.review_changes_field))

    private fun string(id: Int): String = context.getString(id)

    private fun tab(label: Int): SemanticsMatcher = hasText(string(label)) and hasClickAction()

    /** Puts the device in the state named [name], and waits until the app has the layout of its display. */
    private fun fold(name: String) {
        enter(name)
        if (name == CLOSED) hides(rail) else shows(rail)
    }

    private fun enter(name: String) {
        shell("cmd device_state state ${states[name]}")
        unlock()
    }

    /**
     * Shows the app again after a fold, which puts the device to sleep behind
     * its keyguard, now and then only once the display has changed. The rule
     * never becomes idle when it starts to wait on a window the fold replaces.
     */
    private fun unlock() {
        var tries = 0
        do {
            automation.waitForIdle(QUIET_MILLIS, WAIT_MILLIS)
            val hidden = !power.isInteractive || keyguard.isKeyguardLocked
            if (hidden) {
                shell("input keyevent KEYCODE_WAKEUP")
                shell("wm dismiss-keyguard")
            }
        } while (hidden && ++tries < TRIES)
    }

    private fun keepsNotes() {
        shows(notes)
        compose.onNode(notes).assert(hasText(TYPED))
    }

    /** Scrolls the review on screen, never the queue beside it, until [node] shows. */
    private fun scrollReviewTo(node: SemanticsMatcher) {
        val review = hasScrollToNodeAction() and !hasAnyDescendant(reviewRow) and !rail
        shows(review)
        compose.onNode(review).performScrollToNode(node)
    }

    private fun signIn() {
        val launch = Intent(context, MainActivity::class.java).putExtra(SignInViewModel.STUB_EXTRA, "allow")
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

    private fun hides(node: SemanticsMatcher) = compose.waitUntilDoesNotExist(node, WAIT_MILLIS)

    /** Runs [command] as the shell user and returns what it printed, read to its end so that it has finished. */
    private fun shell(command: String): String {
        val output = automation.executeShellCommand(command)
        return ParcelFileDescriptor.AutoCloseInputStream(output).bufferedReader().use { reader -> reader.readText() }
    }

    private companion object {
        const val WAIT_MILLIS = 10_000L

        /** How long nothing changes on screen once a fold has settled. */
        const val QUIET_MILLIS = 1_000L
        const val TRIES = 5
        const val CLOSED = "CLOSED"
        const val HALF_OPENED = "HALF_OPENED"
        const val OPENED = "OPENED"

        /** A state as `cmd device_state print-states` prints it, found by its name since the number is the device's. */
        val STATE = Regex("identifier=(\\d+), name='([^']+)'")

        /** The decisions waiting in the stub's fixtures, and the first review's texts. */
        const val COUNT = 4
        const val TITLE = "Add a sign-in screen"
        const val SUMMARY = "Adds the sign-in screen and its view model, with tests for both themes."
        const val FILE = "SignInViewModelTests.swift"
        const val TYPED = "Rotate the keys"
    }
}
