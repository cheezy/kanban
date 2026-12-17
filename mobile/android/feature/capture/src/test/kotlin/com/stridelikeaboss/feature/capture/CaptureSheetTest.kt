package com.stridelikeaboss.feature.capture

import android.content.Context
import androidx.compose.material3.R as Material3R
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.getBoundsInRoot
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.isRoot
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.height
import androidx.compose.ui.unit.width
import androidx.core.graphics.Insets
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.data.CaptureKind
import com.stridelikeaboss.core.data.CaptureResult
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme
import kotlin.math.roundToInt
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowDialog

/**
 * What the New task sheet shows for each state its view model gives it, what
 * TalkBack reads, which action each control sends, and the AndroidCapture
 * board's sizes and insets, each test's name saying which value it holds.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h1400dp-xxhdpi")
class CaptureSheetTest {
    @get:Rule
    val compose = createComposeRule()

    private val context: Context = ApplicationProvider.getApplicationContext()
    private val calls = mutableListOf<String>()
    private val actions = CaptureActions(
        openMenu = { calls += "open menu" },
        closeMenu = { calls += "close menu" },
        chooseBoard = { id -> calls += "board $id" },
        chooseKind = { kind -> calls += "kind $kind" },
        typeTitle = { title -> calls += "title $title" },
        typeAbout = { about -> calls += "about $about" },
        save = { calls += "save" },
        dismiss = { calls += "dismiss" },
        closeNotice = { calls += "close notice" },
        reload = { calls += "reload" }
    )

    @Before
    fun checks() {
        compose.enableAccessibilityChecks()
    }

    @Test
    fun `the sheet shows its title and below it a Cancel button that closes it`() {
        show(FILLED)

        val title = compose.onNode(isHeading() and hasText(string(DesignR.string.shell_new_task)))
        val cancel = compose.onNodeWithTag(CaptureTags.CANCEL)
        title.assertIsDisplayed()
        cancel.assertTextEquals(string(DesignR.string.capture_cancel))
        assertTrue(cancel.getBoundsInRoot().top >= title.getBoundsInRoot().bottom)
        cancel.performClick()

        assertEquals(listOf("dismiss"), calls)
    }

    @Test
    fun `the board row names the chosen board and opens the menu`() {
        show(FILLED)

        compose.onNodeWithText(string(DesignR.string.capture_board)).assertIsDisplayed()
        compose.onNodeWithText(Captures.web.name).assertIsDisplayed()
        compose.onNodeWithTag(CaptureTags.BOARD).assertIsEnabled().performClick()

        assertEquals(listOf("open menu"), calls)
    }

    @Test
    fun `the board menu files the boards under their headings and ticks the chosen one`() {
        show(FILLED.copy(menuOpen = true))

        compose.onNode(isHeading() and hasText("Platform")).assertExists()
        compose.onNode(isHeading() and hasText(string(DesignR.string.boards_group_personal))).assertExists()
        compose.onNode(isHeading() and hasText(string(DesignR.string.boards_group_shared))).assertExists()
        compose.onNode(hasTestTag(CaptureTags.MENU_ROW) and hasText(Captures.web.name)).assertIsSelected()
        compose.onNode(hasTestTag(CaptureTags.MENU_ROW) and hasText(Captures.api.name)).assertIsNotSelected()
    }

    @Test
    fun `each board in the menu is a radio button TalkBack reads by name`() {
        show(FILLED.copy(menuOpen = true))

        compose.onAllNodes(hasTestTag(CaptureTags.MENU_ROW))
            .assertCountEquals(Captures.all.size)
        compose.onNode(hasTestTag(CaptureTags.MENU_ROW) and hasText(Captures.shared.name))
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.RadioButton))
    }

    @Test
    fun `a board chosen in the menu is sent to the view model`() {
        show(FILLED.copy(menuOpen = true))

        compose.onNode(hasTestTag(CaptureTags.MENU_ROW) and hasText(Captures.api.name)).performClick()

        assertEquals(listOf("board ${Captures.api.id}"), calls)
    }

    @Test
    fun `with no boards the sheet says so and the board row cannot open`() {
        show(NO_BOARDS)

        compose.onNodeWithTag(CaptureTags.NO_BOARDS)
            .assertTextEquals(string(DesignR.string.capture_no_boards))
        compose.onNodeWithTag(CaptureTags.BOARD).assertIsNotEnabled()
        compose.onNodeWithTag(CaptureTags.SAVE).assertIsNotEnabled()
    }

    @Test
    fun `Work is chosen and a tap on Defect sends Defect`() {
        show(FILLED)

        compose.onNodeWithText(string(DesignR.string.capture_work)).assertIsSelected()
        compose.onNodeWithText(string(DesignR.string.capture_defect)).assertIsNotSelected().performClick()

        assertEquals(listOf("kind ${CaptureKind.DEFECT}"), calls)
    }

    @Test
    fun `the Work and Defect segments are radio buttons in a group TalkBack names Type`() {
        show(FILLED)

        compose.onNodeWithContentDescription(string(DesignR.string.capture_type)).assertExists()
        compose.onNodeWithText(string(DesignR.string.capture_defect))
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.RadioButton))
    }

    @Test
    fun `what is typed in the title field is sent to the view model`() {
        show(Captures.state())

        compose.onNodeWithTag(CaptureTags.TITLE).performTextReplacement("Rotate the keys")

        assertEquals(listOf("title Rotate the keys"), calls)
    }

    @Test
    fun `what is typed in the about field is sent to the view model`() {
        show(Captures.state())

        compose.onNodeWithTag(CaptureTags.ABOUT).performTextReplacement("Before Friday.")

        assertEquals(listOf("about Before Friday."), calls)
    }

    @Test
    fun `the title field is labelled for TalkBack once, on the field`() {
        show(Captures.state())

        assertLabelledOnce(string(DesignR.string.capture_title))
    }

    @Test
    fun `the about field is labelled for TalkBack once, on the field`() {
        show(Captures.state())

        assertLabelledOnce(string(DesignR.string.capture_about))
    }

    private fun assertLabelledOnce(label: String) {
        compose.onAllNodes(hasText(label)).assertCountEquals(1)
        compose.onNode(hasText(label) and hasSetTextAction())
            .assert(SemanticsMatcher.keyNotDefined(SemanticsProperties.ContentDescription))
    }

    @Test
    fun `an empty title leaves Save disabled`() {
        show(Captures.state())

        compose.onNodeWithTag(CaptureTags.SAVE).assertIsNotEnabled()
    }

    @Test
    fun `a titled task on a chosen board can be saved`() {
        show(FILLED)

        compose.onNodeWithTag(CaptureTags.SAVE)
            .assertTextEquals(string(DesignR.string.capture_save))
            .assertIsEnabled()
            .performClick()

        assertEquals(listOf("save"), calls)
    }

    @Test
    fun `the longest title the server takes is shown whole`() {
        show(Captures.state(title = Captures.longestTitle))

        compose.onNodeWithTag(CaptureTags.TITLE).assert(hasText(Captures.longestTitle))
        compose.onNodeWithTag(CaptureTags.SAVE).assertIsEnabled()
    }

    @Test
    fun `a title the server refused shows its reason under the field`() {
        show(FILLED.copy(titleError = REFUSAL))

        compose.onNodeWithTag(CaptureTags.TITLE_ERROR).assertTextEquals(REFUSAL)
        val title = compose.onNodeWithTag(CaptureTags.TITLE).getBoundsInRoot()
        assertTrue(compose.onNodeWithTag(CaptureTags.TITLE_ERROR).getBoundsInRoot().top >= title.bottom)
    }

    @Test
    fun `offline the sheet says saving needs a connection and Save waits`() {
        show(FILLED.copy(online = false))

        compose.onNodeWithTag(CaptureTags.OFFLINE)
            .assertTextEquals(string(DesignR.string.capture_needs_connection))
        compose.onNodeWithTag(CaptureTags.SAVE).assertIsNotEnabled()
    }

    @Test
    fun `boards that could not load say Stride was unreachable and Reload asks again`() {
        show(UNREACHABLE)

        compose.onNodeWithText(string(DesignR.string.sign_in_network_error)).assertIsDisplayed()
        compose.onNodeWithTag(CaptureTags.RELOAD)
            .assertTextEquals(string(DesignR.string.review_reload))
            .performClick()

        assertEquals(listOf("reload"), calls)
    }

    @Test
    fun `a saved task says which board it went to and Cancel reads Close`() {
        show(SAVED)

        compose.onNodeWithText(string(DesignR.string.capture_saved, Captures.web.name)).assertIsDisplayed()
        compose.onNodeWithTag(CaptureTags.CANCEL).assertTextEquals(string(DesignR.string.shell_close)).performClick()

        assertEquals(listOf("dismiss"), calls)
    }

    @Test
    fun `the saved notice closes`() {
        show(SAVED)

        compose.onNode(
            hasClickAction() and SemanticsMatcher.expectValue(
                SemanticsProperties.ContentDescription,
                listOf(string(DesignR.string.shell_close))
            )
        ).performClick()

        assertEquals(listOf("close notice"), calls)
    }

    @Test
    fun `a refused save says why in a notice`() {
        show(FILLED.copy(notice = CaptureNotice.of(CaptureResult.BacklogFull)))

        compose.onNodeWithText(string(DesignR.string.capture_backlog_full)).assertIsDisplayed()
    }

    @Test
    fun `while a task is saving Cancel and Save wait`() {
        show(FILLED.copy(saving = true))

        compose.onNodeWithTag(CaptureTags.CANCEL).assertIsNotEnabled()
        compose.onNodeWithTag(CaptureTags.SAVE).assertIsNotEnabled()
        compose.onNodeWithTag(CaptureTags.BOARD).assertIsNotEnabled()
    }

    @Test
    fun `while a task is saving its handle cannot dismiss the sheet`() {
        show(FILLED.copy(saving = true))

        dismissFromHandle()

        assertEquals(emptyList<String>(), calls)
    }

    @Test
    fun `a sheet that is not saving is dismissed from its handle`() {
        show(FILLED)

        dismissFromHandle()

        assertEquals(listOf("dismiss"), calls)
    }

    @Test
    fun `Cancel is at least 48 dp each way`() {
        show(FILLED)

        val cancel = compose.onNodeWithTag(CaptureTags.CANCEL).getUnclippedBoundsInRoot()
        assertTrue("$cancel", cancel.width >= 48.dp && cancel.height >= 48.dp)
    }

    @Test
    fun `Save is the design's 48 dp pill`() {
        show(FILLED)

        val save = compose.onNodeWithTag(CaptureTags.SAVE).getUnclippedBoundsInRoot()
        assertEquals(48, save.height.value.roundToInt())
    }

    @Test
    fun `the board row is the design's 56 dp row`() {
        show(FILLED)

        val row = compose.onNodeWithTag(CaptureTags.BOARD).getUnclippedBoundsInRoot()
        assertEquals(56, row.height.value.roundToInt())
    }

    @Test
    fun `the drag handle is at least 48 dp each way`() {
        show(FILLED)

        val handle = compose.onNodeWithContentDescription(dragHandle()).getUnclippedBoundsInRoot()
        assertTrue("$handle", handle.width >= 48.dp && handle.height >= 48.dp)
    }

    @Test
    fun `the grabber has the design's 18 dp above it and 18 dp below it to the title`() {
        show(FILLED)

        val handle = compose.onNodeWithContentDescription(dragHandle()).getUnclippedBoundsInRoot()
        val grabber =
            compose.onNodeWithContentDescription(dragHandle(), useUnmergedTree = true).getUnclippedBoundsInRoot()
        val title =
            compose.onNode(isHeading() and hasText(string(DesignR.string.shell_new_task))).getUnclippedBoundsInRoot()
        assertEquals(
            listOf(18f, 18f),
            listOf(grabber.top - handle.top, title.top - grabber.bottom).map { it.value.roundToInt().toFloat() }
        )
    }

    @Test
    fun `the title is the design's 22 sp line at a line height of 1_45`() {
        show(FILLED)

        val title =
            compose.onNode(isHeading() and hasText(string(DesignR.string.shell_new_task))).getUnclippedBoundsInRoot()
        assertEquals(32, title.height.value.roundToInt())
    }

    @Test
    fun `the buttons sit directly on the system's navigation bar`() {
        show(FILLED)
        compose.runOnUiThread {
            val view = ShadowDialog.getLatestDialog().window!!.decorView
            val px = (SYSTEM_BAR.value * view.resources.displayMetrics.density).roundToInt()
            val insets = WindowInsetsCompat.Builder()
                .setInsets(WindowInsetsCompat.Type.navigationBars(), Insets.of(0, 0, 0, px))
                .build()
            ViewCompat.dispatchApplyWindowInsets(view, insets)
        }

        val sheetRoot = compose.onAllNodes(isRoot()).fetchSemanticsNodes().last().boundsInRoot
        val cancel = compose.onNodeWithTag(CaptureTags.CANCEL).getUnclippedBoundsInRoot()
        val below = with(compose.density) { (sheetRoot.bottom - cancel.bottom.toPx()).toDp() }
        assertEquals(SYSTEM_BAR.value.roundToInt(), below.value.roundToInt())
    }

    @Test
    fun `offline with no boards on the device says so and offers no Reload`() {
        show(NOTHING_SAVED)

        compose.onNodeWithTag(CaptureTags.LOAD_PROBLEM).assertIsDisplayed()
        compose.onNodeWithText(string(DesignR.string.now_offline_nothing)).assertIsDisplayed()
        compose.onNodeWithTag(CaptureTags.RELOAD).assertDoesNotExist()
    }

    private fun show(state: CaptureUiState) {
        compose.setContent { StrideTheme { CaptureSheet(state, actions) } }
    }

    /** Dismisses the sheet as TalkBack does, through the action on its drag handle. */
    private fun dismissFromHandle() {
        compose.onNodeWithContentDescription(dragHandle()).performSemanticsAction(SemanticsActions.Dismiss)
        compose.waitForIdle()
    }

    /** Material's TalkBack label for a sheet's drag handle. */
    private fun dragHandle(): String = string(Material3R.string.m3c_bottom_sheet_drag_handle_description)

    private fun string(id: Int, vararg args: Any): String = context.getString(id, *args)

    private companion object {
        const val REFUSAL = "should be at most 255 character(s)"
        val SYSTEM_BAR = 48.dp
        val FILLED = Captures.state(title = "Ask legal about the export retention period")
        val SAVED = Captures.state().copy(saved = true, notice = CaptureNotice.saved(Captures.web.name))
        val UNREACHABLE = CaptureUiState(open = true, loadFailed = true)
        val NOTHING_SAVED = CaptureUiState(open = true, loadFailed = true, online = false)
        val NO_BOARDS = Captures.state(boards = emptyList(), chosen = null)
    }
}
