package com.stridelikeaboss.feature.review

import android.view.KeyEvent as AndroidKeyEvent
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.isRoot
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.performKeyInput
import androidx.compose.ui.test.pressKey
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.auth.ApprovalOutcome
import com.stridelikeaboss.core.data.Review
import com.stridelikeaboss.core.designsystem.StrideTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** The shortcuts through the routes and their view models, as the app wires them: A signs only through the prompt. */
@OptIn(ExperimentalTestApi::class)
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w1192dp-h1700dp-xhdpi")
class ReviewShortcutsRouteTest {
    @get:Rule
    val compose = createComposeRule()

    private var models = ReviewRouteModels()
    private var covered by mutableStateOf(false)
    private var taskId by mutableStateOf(Reviews.TASK_ID)

    @Test
    fun `beside the queue A runs the Approve button's path, which asks the biometric prompt once`() {
        show { Workspace() }

        press("A")

        assertEquals(1, models.signing.prompts.size)
        assertEquals(1, models.approval.approvals.size)
    }

    @Test
    fun `on the phone A runs the Approve button's path, which asks the biometric prompt once`() {
        show { Phone() }

        press("A")

        assertEquals(1, models.signing.prompts.size)
        assertEquals(1, models.approval.approvals.size)
    }

    @Test
    fun `A approves nothing when the biometric prompt is closed`() {
        models.signing.outcome = ApprovalOutcome.Cancelled
        show { Workspace() }

        press("A")

        assertEquals(1, models.signing.prompts.size)
        assertEquals(emptyList<Any>(), models.approval.approvals)
        assertNull(models.review.uiState.value.approved)
    }

    @Test
    fun `A on a large change the server keeps elsewhere asks no prompt`() {
        show(Reviews.large) { Workspace() }

        press("A")

        assertEquals(0, models.signing.prompts.size)
    }

    @Test
    fun `beside the queue R opens the sheet, and A behind it asks no prompt`() {
        show { Workspace() }

        press("R")
        assertTrue(models.changes.uiState.value.open)
        press("A")

        assertEquals(0, models.signing.prompts.size)
    }

    @Test
    fun `on the phone R opens the sheet, and J behind it stays on the review`() {
        show { Phone() }

        press("R")
        assertTrue(models.changes.uiState.value.open)
        press("J")

        assertEquals(Reviews.TASK_ID, taskId)
    }

    @Test
    fun `beside the queue nothing works under a sheet of the shell's`() {
        covered = true
        show { Workspace() }

        press("JFAR")

        assertUntouched()
    }

    @Test
    fun `on the phone nothing works under a sheet of the shell's`() {
        covered = true
        show { Phone() }

        press("JAR")

        assertUntouched()
    }

    @Test
    fun `on the phone J and K walk the queue the Review screen loaded`() {
        show { Phone() }

        press("JJJK")

        assertEquals(MIDDLE, taskId)
    }

    @Test
    fun `beside the queue J picks the next review and the keys work on it`() {
        show { Workspace() }

        press("JA")

        assertEquals(MIDDLE, taskId)
        assertEquals(1, models.signing.prompts.size)
    }

    @Test
    fun `beside the queue F turns to the next file, and from the last back to the first`() {
        show { Workspace() }
        val count = models.diff.uiState.value.pageCount

        press("F")
        assertEquals(1, models.diff.uiState.value.page)

        repeat(count - 1) { press("F") }
        assertEquals(0, models.diff.uiState.value.page)
    }

    @Test
    fun `on the file screen F turns to the next file`() {
        show { DiffRoute(models.diff, Reviews.TASK_ID, FLAGGED_FILE, covered, onBack = {}) }

        press("F")

        assertEquals(1, models.diff.uiState.value.page)
    }

    @Test
    fun `on the file screen F waits under a sheet of the shell's`() {
        covered = true
        show { DiffRoute(models.diff, Reviews.TASK_ID, FLAGGED_FILE, covered, onBack = {}) }

        press("F")

        assertEquals(0, models.diff.uiState.value.page)
    }

    private fun assertUntouched() {
        assertEquals(Reviews.TASK_ID, taskId)
        assertEquals(0, models.diff.uiState.value.page)
        assertEquals(0, models.signing.prompts.size)
        assertEquals(false, models.changes.uiState.value.open)
    }

    /** Presses each key in the screen's own window, which lies under a sheet's. */
    private fun press(letters: String) {
        for (letter in letters) {
            val key = Key(AndroidKeyEvent.keyCodeFromString("KEYCODE_$letter"))
            compose.onAllNodes(isRoot()).onFirst().performKeyInput { pressKey(key) }
            compose.waitForIdle()
        }
    }

    private fun show(review: Review = Workspaces.review, content: @Composable () -> Unit) {
        models = ReviewRouteModels(review).also { made -> made.signing.outcome = models.signing.outcome }
        models.queue.start()
        compose.setContent { StrideTheme(darkTheme = false, content = content) }
        compose.waitForIdle()
    }

    @Composable
    private fun Workspace() = ReviewWorkspaceRoute(
        models.queue,
        models.review,
        models.changes,
        models.diff,
        models.workspace,
        taskId,
        covered,
        navigator
    )

    @Composable
    private fun Phone() = ReviewRoute(
        models.review,
        models.changes,
        models.diff,
        models.queue,
        taskId,
        covered,
        onOpenFile = {},
        onNext = {},
        onShow = { shown -> taskId = shown },
        onSeePlans = {},
        onOpenOnWeb = {}
    )

    private val navigator = object : ReviewWorkspaceNavigator {
        override fun pick(taskId: Int) {
            this@ReviewShortcutsRouteTest.taskId = taskId
        }

        override fun next(taskId: Int) = Unit

        override fun ended(taskId: Int) = Unit

        override fun showsFile(taskId: Int, index: Int?) = Unit

        override fun seePlans() = Unit

        override fun openOnWeb(taskId: Int) = Unit
    }

    private companion object {
        const val MIDDLE = 2694

        /** The index of the flagged file, which pages first. */
        const val FLAGGED_FILE = 2
    }
}
