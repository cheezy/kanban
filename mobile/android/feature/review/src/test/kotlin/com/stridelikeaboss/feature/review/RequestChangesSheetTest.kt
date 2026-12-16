package com.stridelikeaboss.feature.review

import android.content.Context
import androidx.compose.material3.R as Material3R
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.unit.dp
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.data.ReviewSection
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** The Request changes sheet's taps and what it shows, over a fixed state. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h1400dp-xxhdpi")
class RequestChangesSheetTest {
    @get:Rule
    val compose = createComposeRule()

    private val context: Context = ApplicationProvider.getApplicationContext()
    private val typed = mutableListOf<String>()
    private val added = mutableListOf<ChangesFinding>()
    private var sends = 0
    private var dismissals = 0
    private var planDismissals = 0
    private var plans = 0

    @Before
    fun checks() {
        compose.enableAccessibilityChecks()
    }

    @Test
    fun `the sheet names the task and sends what is typed`() {
        show(WRITTEN)

        compose.onNodeWithText(string(DesignR.string.review_request_changes)).assertIsDisplayed()
        compose.onNodeWithText("W2701").assertIsDisplayed()
        compose.onNodeWithText("Add seat count to org admin page").assertIsDisplayed()
        compose.onNodeWithTag(ReviewTags.CHANGES_FIELD).performTextReplacement("Cover the empty list.")
        compose.onNodeWithTag(ReviewTags.CHANGES_SEND).assertIsEnabled().performClick()
        compose.onNodeWithTag(ReviewTags.CHANGES_CANCEL).performClick()

        assertEquals(listOf("Cover the empty list."), typed)
        assertEquals(1, sends)
        assertEquals(1, dismissals)
    }

    @Test
    fun `the field is labelled for TalkBack once`() {
        show(EMPTY)

        compose.onNodeWithTag(ReviewTags.CHANGES_FIELD)
            .assert(hasText(string(DesignR.string.review_changes_field)))
            .assert(SemanticsMatcher.keyNotDefined(SemanticsProperties.ContentDescription))
        compose.onAllNodes(hasText(string(DesignR.string.review_changes_field))).assertCountEquals(1)
        compose.onNode(hasText(string(DesignR.string.review_changes_field)) and hasSetTextAction()).assertExists()
    }

    @Test
    fun `an empty field leaves Send disabled`() {
        show(EMPTY)

        compose.onNodeWithTag(ReviewTags.CHANGES_SEND).assertIsNotEnabled()
    }

    @Test
    fun `a chip names its verdict and adds its note`() {
        show(EMPTY)

        compose.onNodeWithTag(ReviewTags.CHANGES_CHIP)
            .assert(hasText(context.getString(DesignR.string.review_changes_add_finding, verdictLabel())))
            .performClick()

        assertEquals(listOf(ChangesFinding(ReviewSection.PATTERNS, Reviews.FAILED_NOTE)), added)
    }

    @Test
    fun `a chip whose note is in is disabled`() {
        show(WRITTEN)

        compose.onNodeWithTag(ReviewTags.CHANGES_CHIP).assertIsNotEnabled()
    }

    @Test
    fun `a chip is drawn 32 dp tall as its board says and takes a 48 dp touch`() {
        show(EMPTY)

        val chip = compose.onNodeWithTag(ReviewTags.CHANGES_CHIP).fetchSemanticsNode()
        assertEquals(32f, with(compose.density) { chip.size.height.toDp() }.value, 0.5f)
        val touch = with(compose.density) { chip.touchBoundsInRoot.height.toDp() }
        assertTrue("the chip's touch area is $touch tall", touch >= 48.dp)
    }

    @Test
    fun `the footnote names the agent who picks the changes up`() {
        show(EMPTY)

        compose.onNodeWithText(context.getString(DesignR.string.review_changes_footnote, "Claude")).assertIsDisplayed()
        compose.onNodeWithText(string(DesignR.string.review_changes_dictate)).assertIsDisplayed()
    }

    @Test
    fun `notes the server would refuse say why and Send waits`() {
        show(EMPTY.copy(text = "a".repeat(ChangesNotes.MAX_CODEPOINTS + 1)))

        compose.onNodeWithTag(ReviewTags.CHANGES_MESSAGE)
            .assert(hasText(string(DesignR.string.review_changes_too_long)))
        compose.onNodeWithTag(ReviewTags.CHANGES_SEND).assertIsNotEnabled()
    }

    @Test
    fun `offline the sheet says Needs a connection and Send waits`() {
        show(WRITTEN.copy(online = false))

        compose.onNodeWithText(string(DesignR.string.now_needs_connection)).assertIsDisplayed()
        compose.onNodeWithTag(ReviewTags.CHANGES_SEND).assertIsNotEnabled()
    }

    @Test
    fun `a failed send says so and keeps the notes`() {
        show(WRITTEN.copy(problem = RequestChangesProblem.FAILED))

        compose.onNodeWithText(string(DesignR.string.now_action_failed)).assertIsDisplayed()
        compose.onNodeWithTag(ReviewTags.CHANGES_SEND).assertIsEnabled()
    }

    @Test
    fun `plan_required shows the plans link in the sheet`() {
        show(WRITTEN.copy(planRequired = true))

        compose.onNodeWithTag(ReviewTags.SEE_PLANS).performClick()
        compose.onNodeWithContentDescription(string(DesignR.string.shell_close)).performClick()

        assertEquals(1, plans)
        assertEquals(1, planDismissals)
    }

    @Test
    fun `while sending Send and Cancel wait`() {
        show(WRITTEN.copy(sending = true))

        compose.onNodeWithTag(ReviewTags.CHANGES_SEND).assertIsNotEnabled()
        compose.onNodeWithTag(ReviewTags.CHANGES_CANCEL).assertIsNotEnabled()
    }

    @Test
    fun `the handle dismisses the sheet`() {
        show(WRITTEN)

        dismissFromHandle()

        assertEquals(1, dismissals)
    }

    @Test
    fun `while sending the handle cannot dismiss the sheet`() {
        show(WRITTEN.copy(sending = true))

        dismissFromHandle()

        assertEquals(0, dismissals)
    }

    @Test
    fun `a closed sheet shows nothing`() {
        show(RequestChangesUiState())

        compose.onAllNodes(hasText(string(DesignR.string.review_request_changes))).assertCountEquals(0)
    }

    private fun show(state: RequestChangesUiState) {
        compose.setContent {
            StrideTheme {
                RequestChangesSheet(
                    state,
                    RequestChangesActions(
                        onType = { text -> typed += text },
                        onAdd = { finding -> added += finding },
                        onSend = { sends += 1 },
                        onDismiss = { dismissals += 1 },
                        onDismissPlan = { planDismissals += 1 },
                        onSeePlans = { plans += 1 }
                    )
                )
            }
        }
        compose.waitForIdle()
    }

    private fun dismissFromHandle() {
        compose.onNodeWithContentDescription(string(Material3R.string.m3c_bottom_sheet_drag_handle_description))
            .performSemanticsAction(SemanticsActions.Dismiss)
        compose.waitForIdle()
    }

    private fun verdictLabel(): String = string(ReviewSection.PATTERNS.label)

    private fun string(id: Int): String = context.getString(id)

    private companion object {
        val EMPTY = RequestChangesUiState(target = seatCountTarget())
        val WRITTEN = EMPTY.copy(text = Reviews.FAILED_NOTE)
    }
}
