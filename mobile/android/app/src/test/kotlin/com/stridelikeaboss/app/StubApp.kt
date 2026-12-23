package com.stridelikeaboss.app

import android.app.Application
import android.content.Intent
import androidx.annotation.StringRes
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasAnyDescendant
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasScrollToNodeAction
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.isSelected
import androidx.compose.ui.test.junit4.ComposeTestRule
import androidx.compose.ui.test.onLast
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performTextReplacement
import androidx.test.core.app.ApplicationProvider
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.core.designsystem.R as DesignR

/** The running app over the shared fixtures, as a test of its layouts drives it at any window size. */
internal class StubApp(private val compose: ComposeTestRule) {
    private val app = ApplicationProvider.getApplicationContext<Application>()
    val launch: Intent = Intent(app, MainActivity::class.java).putExtra(SignInViewModel.STUB_EXTRA, "allow")

    fun string(@StringRes id: Int, vararg args: Any): String = app.getString(id, *args)

    /** Presses Sign in and waits for the shell's summary. */
    fun signIn() {
        val action = hasText(string(DesignR.string.sign_in_action))
        shows(action)
        compose.onNode(action).performScrollTo().performClick()
        val waiting = app.resources.getQuantityString(DesignR.plurals.goal_waiting_on_you, COUNT, COUNT)
        shows(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, waiting))
    }

    fun openTargets() {
        tap(tab(Destination.AGENTS))
        tap(hasText(string(DesignR.string.agents_side_targets)) and hasClickAction())
        shows(targetRow)
    }

    fun pickTarget() {
        openTargets()
        tap(targetRow)
        shows(risk)
    }

    /** Opens the picked target's one goal, which is not the list's row of the same name. */
    fun openGoal() {
        pickTarget()
        val row = hasText(GOAL) and hasClickAction()
        compose.waitUntilAtLeastOneExists(row, WAIT_MILLIS)
        compose.onAllNodes(row).onLast().performScrollTo().performClick()
        shows(partOfTarget)
    }

    fun openTaskOverGoal() {
        openGoal()
        tap(hasText(GOAL_TASK) and hasClickAction())
        shows(taskTitle)
    }

    /** Opens Review and the fixtures' first review from its queue. */
    fun pickReview() {
        tap(tab(Destination.REVIEW))
        tap(reviewRow)
        shows(reviewSummary)
    }

    /** Opens the Request changes sheet of the review on screen and types [text] in it. */
    fun draftChanges(text: String) {
        tap(requestChanges)
        shows(changesField)
        compose.onNode(changesField).performTextReplacement(text)
    }

    /** Opens [file] of the phone's review from its row, and waits until it shows. */
    fun openFile(file: String) {
        scrollReviewTo(fileRow(file))
        tap(fileRow(file))
        shows(fileTitle(file))
    }

    /** Shows [file] beside the workspace's spec from its row, and waits until the row says so. */
    fun pickFile(file: String) {
        scrollReviewTo(fileRow(file))
        tap(fileRow(file))
        marks(file)
    }

    /** Whether the workspace shows [file], which its row says. */
    fun marks(file: String) = scrollReviewTo(fileRow(file) and isSelected())

    fun fileTitle(file: String): SemanticsMatcher = isHeading() and hasText(file)

    /** Scrolls the review on screen, never the queue beside it, until [node] shows. */
    fun scrollReviewTo(node: SemanticsMatcher) {
        val review = hasScrollToNodeAction() and !hasAnyDescendant(reviewRow) and !hasTestTag(RAIL_TAG)
        shows(review)
        compose.onNode(review).performScrollToNode(node)
    }

    fun fileRow(file: String): SemanticsMatcher = hasContentDescription(file, substring = true) and hasClickAction()

    /** Opens the Reply sheet of the fixtures' released card and types [text] in it. */
    fun draftReply(text: String) {
        val reply = hasText(string(DesignR.string.now_reply)) and hasClickAction()
        shows(reply)
        compose.onNode(reply).performScrollTo().performClick()
        shows(replyField)
        compose.onNode(replyField).performTextReplacement(text)
    }

    fun draftNewTask(text: String) {
        shows(captureField)
        compose.onNode(captureField).performTextReplacement(text)
    }

    fun keepsChanges(text: String) = keeps(changesField, text)

    fun keepsNewTask(text: String) = keeps(captureField, text)

    fun keepsReply(text: String) = keeps(replyField, text)

    private fun keeps(field: SemanticsMatcher, text: String) {
        shows(field)
        compose.onNode(field).assert(hasText(text))
    }

    fun tap(control: SemanticsMatcher) {
        shows(control)
        compose.onNode(control).performClick()
    }

    fun shows(node: SemanticsMatcher) = compose.waitUntilExactlyOneExists(node, WAIT_MILLIS)

    fun hides(node: SemanticsMatcher) = compose.waitUntilDoesNotExist(node, WAIT_MILLIS)

    /** A destination of the bar or the rail; the Agents board's own switch has an Agents chip too. */
    fun tab(destination: Destination): SemanticsMatcher =
        hasText(string(destination.label)) and hasClickAction() and !hasAnyAncestor(hasTestTag(AGENTS_SWITCH))

    val rail = hasTestTag(RAIL_TAG)
    val targetRow = hasText(TARGET) and hasClickAction()
    val risk = isHeading() and hasText(string(DesignR.string.target_risk_heading))
    val partOfTarget = hasText(string(DesignR.string.goal_part_of, TARGET))
    val taskTitle = isHeading() and hasText(string(DesignR.string.task_title))
    val pickOne = hasText(string(DesignR.string.agents_detail_empty))
    val backToTargets = hasContentDescription(string(DesignR.string.shell_back_to_targets))
    val requestChanges = hasText(string(DesignR.string.review_request_changes)) and hasClickAction()
    val changesField = hasSetTextAction() and hasText(string(DesignR.string.review_changes_field))
    val replyField = hasSetTextAction() and hasText(string(DesignR.string.now_reply_field))
    val captureField = hasSetTextAction() and hasText(string(DesignR.string.capture_title))

    /** The queue's row of the first review, and what its agent says it did. */
    val reviewRow = hasText(REVIEW_TITLE, substring = true) and hasClickAction()
    val reviewSummary = hasText(REVIEW_SUMMARY)

    companion object {
        const val REVIEW_TASK = 2701
        const val PHONE = "w411dp-h914dp-xxhdpi"
        const val PHONE_ON_ITS_SIDE = "w914dp-h411dp-xxhdpi"
        const val UNFOLDED = "w840dp-h1000dp-xhdpi"
        const val HALF_UNFOLDED = "w414dp-h1000dp-xhdpi"

        /** The Pixel Fold's two displays, each the way up it is held and turned a quarter. */
        const val OUTER = "w411dp-h797dp-420dpi"
        const val OUTER_ON_ITS_SIDE = "w797dp-h411dp-420dpi"
        const val INNER = "w841dp-h701dp-420dpi"
        const val INNER_UPRIGHT = "w701dp-h841dp-420dpi"
        const val TABLET = "w1280dp-h800dp-xhdpi"
        const val TABLET_UPRIGHT = "w800dp-h1280dp-xhdpi"
        const val HALF_TABLET = "w634dp-h800dp-xhdpi"
        private const val WAIT_MILLIS = 5_000L

        // feature:agents' AgentsTags.SWITCH, internal to its module.
        private const val AGENTS_SWITCH = "agents-switch"

        /** The fixtures' decisions waiting, their at-risk target, its goal and that goal's task. */
        private const val COUNT = 4
        private const val TARGET = "1.0 launch"
        private const val GOAL = "Ship the Stride app"
        private const val GOAL_TASK = "Add the goals routes"
        private const val REVIEW_TITLE = "Add a sign-in screen"
        private const val REVIEW_SUMMARY = "Adds the sign-in screen and its view model, with tests for both themes."
    }
}
