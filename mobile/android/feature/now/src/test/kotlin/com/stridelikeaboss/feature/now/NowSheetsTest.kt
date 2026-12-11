package com.stridelikeaboss.feature.now

import android.content.Context
import androidx.compose.material3.R as Material3R
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.getBoundsInRoot
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isRoot
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTextReplacement
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme
import java.time.Duration
import java.util.Locale
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h1400dp-xxhdpi")
class NowSheetsTest {
    @get:Rule
    val compose = createComposeRule()

    private val context: Context = ApplicationProvider.getApplicationContext()
    private val drafts = mutableListOf<String>()
    private var sends = 0
    private var dismissals = 0

    @Before
    fun checks() {
        compose.enableAccessibilityChecks()
    }

    @Test
    fun `the Reply sheet shows the task and sends what is typed`() {
        show(NowUiState(sheet = REPLY.copy(draft = "Board currency, please.")))

        compose.onNodeWithText("W2688").assertIsDisplayed()
        compose.onNodeWithText("Convert invoice totals to board currency").assertIsDisplayed()
        compose.onNodeWithText("Board currency, please.").assertIsDisplayed()
        compose.onNodeWithTag(NowSheetTags.REPLY_FIELD).performTextReplacement("USD everywhere.")
        compose.onNodeWithText(string(DesignR.string.now_reply_send)).assertIsEnabled().performClick()
        compose.onNodeWithText(string(DesignR.string.now_reply_cancel)).performClick()

        assertEquals(listOf("USD everywhere."), drafts)
        assertEquals(1, sends)
        assertEquals(1, dismissals)
    }

    @Test
    fun `the field is labelled for TalkBack`() {
        show(NowUiState(sheet = REPLY))

        compose.onNodeWithTag(NowSheetTags.REPLY_FIELD)
            .assert(hasText(string(DesignR.string.now_reply_field)))
            .assert(SemanticsMatcher.keyNotDefined(SemanticsProperties.ContentDescription))
    }

    @Test
    fun `TalkBack reads the field's label once, on the field`() {
        show(NowUiState(sheet = REPLY))

        compose.onAllNodes(hasText(string(DesignR.string.now_reply_field))).assertCountEquals(1)
        compose.onNode(hasText(string(DesignR.string.now_reply_field)) and hasSetTextAction()).assertExists()
    }

    @Test
    fun `a reply over 10,000 code points says why and Send waits`() {
        show(NowUiState(sheet = REPLY.copy(draft = "a".repeat(10_001))))

        compose.onNodeWithText(string(DesignR.string.now_reply_too_long)).assertExists()
        compose.onNodeWithText(string(DesignR.string.now_reply_send)).assertIsNotEnabled()
    }

    @Test
    fun `the attempt's rows sit 15 dp inside its box`() {
        show(NowUiState(sheet = NowSheet.Attempt(509, "G509", AttemptState.Shown(1, Duration.ofSeconds(48)))))

        val box = compose.onNodeWithTag(NowSheetTags.ATTEMPT_BOX).getBoundsInRoot()
        val row = compose.onNodeWithText(string(DesignR.string.now_attempt_exit_code)).getBoundsInRoot()
        assertEquals(15f, (row.left - box.left).value, 0.5f)
        assertEquals(15f, (box.right - row.right).value, 0.5f)
    }

    @Test
    fun `an empty reply leaves Send disabled`() {
        show(NowUiState(sheet = REPLY))

        compose.onNodeWithText(string(DesignR.string.now_reply_send)).assertIsNotEnabled()
    }

    @Test
    fun `offline the Reply sheet says Needs a connection and Send waits`() {
        show(NowUiState(online = false, sheet = REPLY.copy(draft = "Board currency, please.")))

        compose.onNodeWithText(string(DesignR.string.now_needs_connection)).assertIsDisplayed()
        compose.onNodeWithText(string(DesignR.string.now_reply_send)).assertIsNotEnabled()
    }

    @Test
    fun `while a reply is sending Cancel waits too`() {
        show(NowUiState(sheet = REPLY.copy(draft = "Board currency, please.", sending = true)))

        compose.onNodeWithText(string(DesignR.string.now_reply_send)).assertIsNotEnabled()
        compose.onNodeWithText(string(DesignR.string.now_reply_cancel)).assertIsNotEnabled()
    }

    @Test
    fun `while a reply is sending its handle cannot dismiss the sheet`() {
        show(NowUiState(sheet = REPLY.copy(draft = "Board currency, please.", sending = true)))

        dismissFromHandle()

        assertEquals(0, dismissals)
    }

    @Test
    fun `a reply that is not sending is dismissed from its handle`() {
        show(NowUiState(sheet = REPLY))

        dismissFromHandle()

        assertEquals(1, dismissals)
    }

    @Test
    fun `the attempt sheet shows the exit code and duration and nothing of the output`() {
        show(NowUiState(sheet = NowSheet.Attempt(509, "G509", AttemptState.Shown(1, Duration.ofSeconds(48)))))

        val expected = listOf(
            string(DesignR.string.now_attempt_title),
            "G509",
            string(DesignR.string.now_attempt_exit_code),
            "1",
            string(DesignR.string.now_attempt_duration),
            HookDuration.text(Duration.ofSeconds(48), Locale.getDefault()),
            string(DesignR.string.now_attempt_no_output),
            string(DesignR.string.shell_close)
        )
        assertEquals(expected.sorted(), shownTexts().sorted())
    }

    @Test
    fun `an attempt the agent did not report says Not reported`() {
        show(NowUiState(sheet = NowSheet.Attempt(509, "G509", AttemptState.Shown(null, null))))

        assertEquals(
            2,
            shownTexts().count { text -> text == string(DesignR.string.now_attempt_not_reported) }
        )
    }

    @Test
    fun `an attempt that cannot load says so in place of its rows`() {
        show(NowUiState(sheet = NowSheet.Attempt(509, "G509", AttemptState.Unavailable)))

        compose.onNodeWithText(string(DesignR.string.now_attempt_unavailable)).assertIsDisplayed()
        compose.onAllNodes(hasText(string(DesignR.string.now_attempt_exit_code))).assertCountEquals(0)
        compose.onNodeWithText(string(DesignR.string.shell_close)).performClick()
        assertEquals(1, dismissals)
    }

    @Test
    fun `a notice says what happened and closes`() {
        var closed = 0
        compose.setContent {
            StrideTheme {
                NowScreen(
                    state = NowUiState(notice = NowNotice.TASK_MOVED),
                    onFilter = {},
                    onAction = { _, _ -> },
                    onOpenBoard = {},
                    onCloseNotice = { closed += 1 },
                    timeZone = TimeZone.getTimeZone("UTC")
                )
            }
        }

        compose.onNodeWithText(string(DesignR.string.now_task_moved)).assertIsDisplayed()
        compose.onNodeWithContentDescription(string(DesignR.string.shell_close)).performClick()
        assertEquals(1, closed)
    }

    @Test
    fun `a Backlog that cannot take the task says why`() {
        compose.setContent {
            StrideTheme {
                NowScreen(
                    state = NowUiState(notice = NowNotice.BACKLOG_UNAVAILABLE),
                    onFilter = {},
                    onAction = { _, _ -> },
                    onOpenBoard = {},
                    onCloseNotice = {},
                    timeZone = TimeZone.getTimeZone("UTC")
                )
            }
        }

        compose.onNodeWithText(string(DesignR.string.now_backlog_unavailable)).assertIsDisplayed()
        compose.onAllNodes(hasText(string(DesignR.string.now_action_failed))).assertCountEquals(0)
    }

    private fun show(state: NowUiState) {
        compose.setContent {
            StrideTheme {
                NowSheetHost(
                    state = state,
                    onDraft = { draft -> drafts += draft },
                    onSend = { sends += 1 },
                    onDismiss = { dismissals += 1 }
                )
            }
        }
    }

    /** Dismisses the sheet as TalkBack does, through the action on its drag handle. */
    private fun dismissFromHandle() {
        compose.onNodeWithContentDescription(string(Material3R.string.m3c_bottom_sheet_drag_handle_description))
            .performSemanticsAction(SemanticsActions.Dismiss)
        compose.waitForIdle()
    }

    /** Every text the sheet's window shows, as TalkBack reads it. */
    private fun shownTexts(): List<String> = compose.onAllNodes(isRoot()).fetchSemanticsNodes().flatMap(::texts)

    private fun texts(node: SemanticsNode): List<String> =
        node.config.getOrNull(SemanticsProperties.Text).orEmpty().map { text -> text.text } +
            node.children.flatMap { child -> texts(child) }

    private fun string(id: Int): String = context.getString(id)

    private companion object {
        val REPLY = NowSheet.Reply(2688, "W2688", "Convert invoice totals to board currency")
    }
}
