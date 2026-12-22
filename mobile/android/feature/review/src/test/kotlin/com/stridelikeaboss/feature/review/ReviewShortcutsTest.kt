package com.stridelikeaboss.feature.review

import android.content.Context
import android.view.KeyEvent as AndroidKeyEvent
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.InputMode
import androidx.compose.ui.input.InputModeManager
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.platform.LocalInputModeManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.assertIsFocused
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performKeyInput
import androidx.compose.ui.test.performKeyPress
import androidx.compose.ui.test.pressKey
import androidx.compose.ui.test.requestFocus
import androidx.compose.ui.test.withKeyDown
import androidx.compose.ui.unit.dp
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** What J, K, F, A and R send from a hardware keyboard on the workspace, the phone's review and the file screen. */
@OptIn(ExperimentalTestApi::class)
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w1192dp-h1700dp-xhdpi")
class ReviewShortcutsTest {
    @get:Rule
    val compose = createComposeRule()

    private val sent = mutableListOf<Any>()
    private var state by mutableStateOf(Workspaces.picked)
    private var queue by mutableStateOf(Workspaces.queue)
    private var covered by mutableStateOf(false)

    @Test
    fun `J and K move the selection`() {
        showWorkspace()

        press("JJK")

        assertEquals(listOf<Any>(MIDDLE, LAST, MIDDLE), sent)
    }

    @Test
    fun `J stops at the end of the queue`() {
        showWorkspace()

        press("JJJJ")

        assertEquals(listOf<Any>(MIDDLE, LAST), sent)
    }

    @Test
    fun `K stops at the start of the queue`() {
        showWorkspace()

        press("KJKK")

        assertEquals(listOf<Any>(MIDDLE, FIRST), sent)
    }

    @Test
    fun `J picks the first review when none is picked`() {
        state = ReviewWorkspaceUiState()
        showWorkspace()

        press("KJ")

        assertEquals(listOf<Any>(FIRST), sent)
    }

    @Test
    fun `J works once a queue that was empty holds a review`() {
        queue = Workspaces.queue.copy(rows = emptyList())
        state = Workspaces.empty
        showWorkspace()
        press("J")

        queue = Workspaces.queue
        press("J")

        assertEquals(listOf<Any>(FIRST), sent)
    }

    @Test
    fun `F asks for the next file`() {
        showWorkspace()

        press("F")

        assertEquals(listOf<Any>("next"), sent)
    }

    @Test
    fun `A and R send what their buttons send`() {
        showWorkspace()

        press("AR")

        assertEquals(listOf<Any>(ReviewDecision.APPROVE, ReviewDecision.REQUEST_CHANGES), sent)
    }

    @Test
    fun `A is disabled for a guarded review, and R is not`() {
        state = Workspaces.elsewhere
        showWorkspace()

        press("AR")

        assertEquals(listOf<Any>(ReviewDecision.REQUEST_CHANGES), sent)
    }

    @Test
    fun `A is disabled for an offline review, and so is R`() {
        state = state.copy(review = state.review.copy(online = false))
        showWorkspace()

        press("AR")

        assertEquals(emptyList<Any>(), sent)
    }

    @Test
    fun `A does nothing while an approval is on its way`() {
        state = state.copy(review = state.review.copy(approving = true))
        showWorkspace()

        press("A")

        assertEquals(emptyList<Any>(), sent)
    }

    @Test
    fun `shortcuts are off while a sheet is open`() {
        state = state.copy(picked = MIDDLE)
        covered = true
        showWorkspace()

        press("JKFAR")

        assertEquals(emptyList<Any>(), sent)
    }

    @Test
    fun `the shortcuts work again once the sheet closes`() {
        showWorkspace()
        covered = true
        press("A")

        covered = false
        press("F")

        assertEquals(listOf<Any>("next"), sent)
    }

    @Test
    fun `shortcuts are ignored while a text field has focus`() {
        showHost { BasicTextField(typed, { text -> typed = text }, Modifier.testTag(FIELD)) }
        focus(FIELD)

        press("JKFAR")

        assertEquals("jkfar", typed)
        assertEquals(emptyList<Any>(), sent)
    }

    @Test
    fun `the keys work again once the focus leaves the text field`() {
        showHost {
            BasicTextField(typed, { text -> typed = text }, Modifier.testTag(FIELD))
            Box(Modifier.size(48.dp).testTag(OTHER).focusable())
        }
        focus(FIELD)
        press("F")

        focus(OTHER)
        press("F")

        assertEquals("f", typed)
        assertEquals(listOf<Any>("next"), sent)
    }

    @Test
    fun `with Ctrl, Alt or Meta a key is not a shortcut`() {
        showWorkspace()

        compose.onRoot().performKeyInput {
            withKeyDown(Key.CtrlLeft) { pressKey(Key.A) }
            withKeyDown(Key.AltLeft) { pressKey(Key.F) }
            withKeyDown(Key.MetaLeft) { pressKey(Key.R) }
        }
        compose.waitForIdle()

        assertEquals(emptyList<Any>(), sent)
    }

    @Test
    fun `with Shift a key is still the shortcut`() {
        showWorkspace()

        compose.onRoot().performKeyInput { withKeyDown(Key.ShiftLeft) { pressKey(Key.F) } }
        compose.waitForIdle()

        assertEquals(listOf<Any>("next"), sent)
    }

    @Test
    fun `a key held down acts once`() {
        showWorkspace()

        send(AndroidKeyEvent(0L, 0L, AndroidKeyEvent.ACTION_DOWN, AndroidKeyEvent.KEYCODE_J, 0))
        send(AndroidKeyEvent(0L, 600L, AndroidKeyEvent.ACTION_DOWN, AndroidKeyEvent.KEYCODE_J, 1))
        send(AndroidKeyEvent(0L, 700L, AndroidKeyEvent.ACTION_UP, AndroidKeyEvent.KEYCODE_J, 0))

        assertEquals(listOf<Any>(MIDDLE), sent)
    }

    @Test
    fun `a Russian keyboard's J key works, though it types another letter`() {
        showWorkspace()

        send(typing(AndroidKeyEvent.KEYCODE_J, 'о'))

        assertEquals(listOf<Any>(MIDDLE), sent)
    }

    @Test
    fun `a Greek keyboard's F key works, though it types another letter`() {
        showWorkspace()

        send(typing(AndroidKeyEvent.KEYCODE_F, 'φ'))

        assertEquals(listOf<Any>("next"), sent)
    }

    @Test
    fun `a Japanese keyboard's A key works, though it types kana`() {
        showWorkspace()

        send(typing(AndroidKeyEvent.KEYCODE_A, 'ち'))

        assertEquals(listOf<Any>(ReviewDecision.APPROVE), sent)
    }

    @Test
    fun `another key that types a j is no shortcut`() {
        showWorkspace()

        send(typing(AndroidKeyEvent.KEYCODE_C, 'j'))

        assertEquals(emptyList<Any>(), sent)
    }

    @Test
    fun `the keys work with the focus on a button inside`() {
        showWorkspace()
        focus(ReviewTags.REQUEST_CHANGES)

        press("F")

        assertEquals(listOf<Any>("next"), sent)
    }

    @Test
    fun `the keys still work after the focused Approve button is disabled`() {
        showWorkspace()
        focus(ReviewTags.APPROVE)
        state = state.copy(review = state.review.copy(approving = true))
        compose.waitForIdle()

        press("F")

        assertEquals(listOf<Any>("next"), sent)
    }

    @Test
    fun `on a guarded review the keys still work after the focused Request changes button is disabled`() {
        state = Workspaces.elsewhere
        showWorkspace()
        focus(ReviewTags.REQUEST_CHANGES)
        state = state.copy(review = state.review.copy(online = false))
        compose.waitForIdle()

        press("F")

        assertEquals(listOf<Any>("next"), sent)
    }

    @Test
    fun `the keys still work after the focused Approve button is gone`() {
        showWorkspace()
        focus(ReviewTags.APPROVE)
        state = Workspaces.decided
        compose.waitForIdle()

        press("J")

        assertEquals(listOf<Any>(MIDDLE), sent)
    }

    @Test
    fun `the keys still work after the focused Approve button gives way to the guard`() {
        showWorkspace()
        focus(ReviewTags.APPROVE)
        state = Workspaces.elsewhere
        compose.waitForIdle()

        press("F")

        assertEquals(listOf<Any>("next"), sent)
    }

    @Test
    fun `the keys still work after the next review takes the focused file row away`() {
        showWorkspace()
        focus(ReviewTags.FILE_ROW)

        press("JF")

        assertEquals(listOf(MIDDLE, "next"), sent)
    }

    @Test
    fun `the keys still work after the focused Close of the approval's problem takes the notice away`() {
        state = state.copy(review = state.review.copy(problem = ApproveProblem.EXPIRED))
        showWorkspace()
        focusOnClose()
        state = state.copy(review = state.review.copy(problem = null))
        compose.waitForIdle()

        press("F")

        assertEquals(listOf<Any>("next"), sent)
    }

    @Test
    fun `the keys still work after the focused Close of the plan notice takes it away`() {
        state = state.copy(review = state.review.copy(planRequired = true))
        showWorkspace()
        focusOnClose()
        state = state.copy(review = state.review.copy(planRequired = false))
        compose.waitForIdle()

        press("F")

        assertEquals(listOf<Any>("next"), sent)
    }

    @Test
    fun `on the phone's review the keys still work after the focused Close takes the notice away`() {
        state = state.copy(review = state.review.copy(problem = ApproveProblem.EXPIRED))
        showPhone()
        focusOnClose()
        state = state.copy(review = state.review.copy(problem = null))
        compose.waitForIdle()

        press("J")

        assertEquals(listOf<Any>(MIDDLE), sent)
    }

    @Test
    fun `the keys still work after an update drops the focused queue row`() {
        showWorkspace()
        val last = queue.rows.last()
        compose.onNode(hasText(last.content.identifier, substring = true) and hasClickAction()).requestFocus()
            .assertIsFocused()
        queue = queue.copy(rows = queue.rows - last)
        compose.waitForIdle()

        press("F")

        assertEquals(listOf<Any>("next"), sent)
    }

    @Test
    fun `the screen leaves the focus to what the person moves it to`() {
        showBesideOther()
        focus(ReviewTags.REQUEST_CHANGES)

        focus(OTHER)
        compose.waitForIdle()

        compose.onNodeWithTag(OTHER).assertIsFocused()
    }

    @Test
    fun `the keys work on another review that opens while the focus is elsewhere`() {
        showBesideOther()
        focus(OTHER)

        state = state.copy(picked = MIDDLE)
        compose.waitForIdle()
        press("F")

        assertEquals(listOf<Any>("next"), sent)
    }

    @Test
    fun `the screen takes the focus back again after the person was elsewhere`() {
        showBesideOther()
        focus(OTHER)
        focus(ReviewTags.APPROVE)
        state = Workspaces.decided
        compose.waitForIdle()

        press("J")

        assertEquals(listOf<Any>(MIDDLE), sent)
    }

    @Test
    fun `the keys work once the sheet the screen opened under closes`() {
        covered = true
        showWorkspace()

        covered = false
        press("F")

        assertEquals(listOf<Any>("next"), sent)
    }

    @Test
    fun `an update of the queue leaves the focus where the person put it`() {
        showBesideOther()
        focus(OTHER)

        queue = queue.copy(rows = queue.rows.take(1))
        compose.waitForIdle()

        compose.onNodeWithTag(OTHER).assertIsFocused()
    }

    @Test
    fun `a sheet that opens keeps the focus`() {
        showBesideOther()
        focus(OTHER)

        covered = true
        compose.waitForIdle()

        compose.onNodeWithTag(OTHER).assertIsFocused()
    }

    @Test
    fun `a guard that comes up leaves the focus on the file row that has it`() {
        showWorkspace()
        focus(ReviewTags.FILE_ROW)

        state = Workspaces.elsewhere
        compose.waitForIdle()

        compose.onAllNodesWithTag(ReviewTags.FILE_ROW).onFirst().assertIsFocused()
    }

    @Test
    fun `on the phone's review J, A and R work and F does nothing`() {
        showPhone()

        press("FJAR")

        assertEquals(listOf<Any>(MIDDLE, ReviewDecision.APPROVE, ReviewDecision.REQUEST_CHANGES), sent)
    }

    @Test
    fun `on the phone's review nothing works under a sheet`() {
        covered = true
        showPhone()

        press("JAR")

        assertEquals(emptyList<Any>(), sent)
    }

    @Test
    fun `on the file screen F turns the file and the other keys do nothing`() {
        showFile()

        press("JKARF")

        assertEquals(listOf<Any>("next"), sent)
    }

    @Test
    fun `on the file screen F does nothing with one file`() {
        state = state.copy(diff = state.diff.copy(files = state.diff.files.take(1)))
        showFile()

        press("F")

        assertEquals(emptyList<Any>(), sent)
    }

    @Test
    fun `on the file screen F does nothing under a sheet`() {
        covered = true
        showFile()

        press("F")

        assertEquals(emptyList<Any>(), sent)
    }

    @Test
    fun `every shortcut has a key and a name of its own`() {
        val shortcuts = ReviewShortcut.entries

        assertEquals("JKFAR", shortcuts.joinToString("") { shortcut -> shortcut.cap })
        assertEquals(
            shortcuts.map { shortcut -> AndroidKeyEvent.keyCodeFromString("KEYCODE_${shortcut.cap}") },
            shortcuts.map { shortcut -> shortcut.keyCode }
        )
        assertEquals(shortcuts.size, shortcuts.map { shortcut -> shortcut.label }.distinct().size)
    }

    private var typed by mutableStateOf("")

    /** Puts the focus on the first node tagged [tag], as Tab does, and checks that it took it. */
    private fun focus(tag: String) {
        compose.onAllNodesWithTag(tag).onFirst().requestFocus().assertIsFocused()
    }

    /** Puts the focus on the Close of the notice on show. */
    private fun focusOnClose() {
        val close = ApplicationProvider.getApplicationContext<Context>().getString(DesignR.string.shell_close)
        compose.onNodeWithContentDescription(close).requestFocus().assertIsFocused()
    }

    private fun press(letters: String) {
        for (letter in letters) {
            val key = Key(AndroidKeyEvent.keyCodeFromString("KEYCODE_$letter"))
            compose.onRoot().performKeyInput { pressKey(key) }
            compose.waitForIdle()
        }
    }

    private fun send(event: AndroidKeyEvent) {
        compose.onRoot().performKeyPress(KeyEvent(event))
        compose.waitForIdle()
    }

    /** The press of [code] on a layout where that key types [letter]. */
    private fun typing(code: Int, letter: Char): AndroidKeyEvent = object : AndroidKeyEvent(ACTION_DOWN, code) {
        override fun getUnicodeChar(): Int = letter.code

        override fun getUnicodeChar(metaState: Int): Int = letter.code
    }

    private fun showWorkspace() = show { Workspace() }

    /** The workspace under something else that can hold the focus. */
    private fun showBesideOther() = show {
        Column {
            Box(Modifier.size(48.dp).testTag(OTHER).focusable())
            Workspace()
        }
    }

    private fun showPhone() = show {
        ReviewScreen(
            state = state.review,
            onOpenFile = {},
            onReload = {},
            onDecide = sent::add,
            onDismissProblem = {},
            onDismissPlan = {},
            onNext = {},
            onSeePlans = {},
            onOpenOnWeb = {},
            timeZone = UTC,
            shortcuts = state.review.shortcuts(Reviews.TASK_ID, queue, covered),
            onShow = sent::add
        )
    }

    private fun showFile() = show {
        DiffScreen(state.diff, files, timeZone = UTC, shortcuts = state.diff.shortcuts(covered))
    }

    private fun showHost(content: @Composable () -> Unit) = show {
        val actions = ReviewShortcutActions(sent::add, files.onNext, sent::add)
        Column(Modifier.reviewShortcuts(state.shortcuts(queue, covered), actions)) { content() }
    }

    private fun show(content: @Composable () -> Unit) {
        compose.setContent {
            CompositionLocalProvider(LocalInputModeManager provides keyboardMode) {
                StrideTheme(darkTheme = false, content = content)
            }
        }
        compose.waitForIdle()
    }

    @Composable
    private fun Workspace() {
        ReviewWorkspaceScreen(
            state,
            queue,
            actions,
            timeZone = UTC,
            shortcuts = state.shortcuts(queue, covered)
        )
    }

    /** The mode a keyboard's Tab puts the screen in; in touch mode a button refuses the focus. */
    private val keyboardMode = object : InputModeManager {
        override val inputMode = InputMode.Keyboard

        override fun requestInputMode(inputMode: InputMode): Boolean = inputMode == InputMode.Keyboard
    }

    private val files = DiffActions(onNext = { sent += "next" }, onPrevious = { sent += "previous" }, onShowPage = {})

    /** The screen's actions, where a pick picks as the shell does. */
    private val actions = ReviewWorkspaceActions(
        onPick = { taskId ->
            sent += taskId
            state = state.copy(picked = taskId)
        },
        onRefresh = {},
        onOpenFile = {},
        onReload = {},
        onDecide = { decision -> sent += decision },
        onDismissProblem = {},
        onDismissPlan = {},
        onNext = {},
        onSeePlans = {},
        onOpenOnWeb = {},
        files = files
    )

    private companion object {
        const val FIRST = 2701
        const val MIDDLE = 2694
        const val LAST = 2690
        const val FIELD = "field"
        const val OTHER = "other"
        val UTC: TimeZone = TimeZone.getTimeZone("UTC")
    }
}
