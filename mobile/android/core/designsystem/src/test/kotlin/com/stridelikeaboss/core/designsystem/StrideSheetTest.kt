package com.stridelikeaboss.core.designsystem

import android.content.Context
import android.graphics.Rect
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.width
import androidx.compose.material3.R as Material3R
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.ViewRootForTest
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotDisplayed
import androidx.compose.ui.test.assertWidthIsAtLeast
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpRect
import androidx.compose.ui.unit.dp
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.component.SheetBody
import com.stridelikeaboss.core.designsystem.component.SheetButtons
import com.stridelikeaboss.core.designsystem.component.SheetTextButton
import com.stridelikeaboss.core.designsystem.component.StrideSheet
import com.stridelikeaboss.core.designsystem.testing.brokenWords
import com.stridelikeaboss.core.designsystem.testing.cutTexts
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** How far a sheet opens, and what it keeps on the window when its content or its text is large. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h914dp-xxhdpi")
class StrideSheetTest {
    @get:Rule
    val compose = createComposeRule()

    private val pressed = mutableListOf<String>()

    @Test
    fun `a sheet taller than half the window opens whole`() {
        show {
            StrideSheet(title = TITLE, onDismissRequest = {}) {
                Spacer(Modifier.height(TALL))
                Text(LAST)
            }
        }

        compose.onNodeWithText(TITLE).assertIsDisplayed()
        compose.onNodeWithText(LAST).assertIsDisplayed()
    }

    @Test
    fun `the drag handle is a 48 dp target each way`() {
        show { LongSheet() }

        handle().assertWidthIsAtLeast(48.dp).assertHeightIsAtLeast(48.dp)
    }

    @Test
    fun `a title as wide as the sheet takes none of TalkBack's 48 dp for the handle`() {
        show { StrideSheet(title = WIDE_TITLE, onDismissRequest = {}) { Text(LAST) } }

        val handle = handle().fetchSemanticsNode()
        val provider = (handle.root as ViewRootForTest).view.accessibilityNodeProvider
        val area = Rect()
        provider.createAccessibilityNodeInfo(handle.id)?.getBoundsInScreen(area)

        assertEquals(48f, area.height() / compose.density.density, 0.5f)
    }

    @Test
    fun `a body taller than the window leaves the buttons in it`() {
        show { LongSheet() }

        compose.onNodeWithText(CANCEL).assertIsDisplayed()
        compose.onNodeWithText(SEND).assertIsDisplayed()
    }

    @Test
    fun `a body taller than the window scrolls to its last row`() {
        show { LongSheet() }
        compose.onNodeWithText(LAST).assertIsNotDisplayed().performScrollTo().assertIsDisplayed()
    }

    @Test
    fun `a short body takes no more than its own height`() {
        show {
            StrideSheet(title = TITLE, onDismissRequest = {}) {
                SheetBody { Text(LAST) }
                Buttons()
            }
        }

        val gap = bounds(CANCEL).top - bounds(LAST).bottom
        assertTrue("$gap", gap < 48.dp)
    }

    @Test
    fun `two buttons that fit share a line at its end`() {
        show { Column(Modifier.width(WIDE)) { Buttons() } }

        assertEquals(bounds(CANCEL).top, bounds(SEND).top)
        assertTrue(bounds(CANCEL).right <= bounds(SEND).left)
    }

    @Test
    @Config(qualifiers = "de-w411dp-h914dp-xxhdpi")
    fun `at the largest text two German buttons stand one under the other, each word whole`() {
        RuntimeEnvironment.setFontScale(2f)
        show { Column(Modifier.width(NARROW)) { Buttons() } }

        assertTrue(bounds(CANCEL).bottom <= bounds(SEND).top)
        assertEquals(emptyList<String>(), compose.cutTexts() + compose.brokenWords())
    }

    @Test
    @Config(qualifiers = "ja-w320dp-h480dp-xxhdpi")
    fun `on the smallest window at the largest text the buttons stay in it and can be pressed`() {
        RuntimeEnvironment.setFontScale(2f)
        show { LongSheet() }

        compose.onNodeWithText(CANCEL).assertIsDisplayed().performClick()
        compose.onNodeWithText(SEND).assertIsDisplayed().performClick()

        assertEquals(listOf(CANCEL, SEND), pressed)
    }

    @Composable
    private fun LongSheet() {
        StrideSheet(title = TITLE, onDismissRequest = {}) {
            SheetBody {
                Spacer(Modifier.height(TALLER_THAN_THE_WINDOW))
                Text(LAST)
            }
            Buttons()
        }
    }

    @Composable
    private fun Buttons() {
        SheetButtons {
            SheetTextButton(CANCEL, onClick = { pressed += CANCEL })
            SheetTextButton(SEND, onClick = { pressed += SEND })
        }
    }

    private fun handle() = compose.onNodeWithContentDescription(
        ApplicationProvider.getApplicationContext<Context>().getString(
            Material3R.string.m3c_bottom_sheet_drag_handle_description
        )
    )

    private fun bounds(text: String): DpRect = compose.onNodeWithText(text).getUnclippedBoundsInRoot()

    private fun show(content: @Composable () -> Unit) {
        compose.setContent { StrideTheme(darkTheme = false) { content() } }
        compose.waitForIdle()
    }

    private companion object {
        const val TITLE = "Sheet"
        const val WIDE_TITLE = "Änderungen an der Prüfung der Sitzplatzzahl anfordern"
        const val LAST = "Last row"
        const val CANCEL = "Abbrechen"
        const val SEND = "Änderungen senden"

        /** More than half the 914 dp window, less than all of it with the title. */
        val TALL = 640.dp
        val TALLER_THAN_THE_WINDOW: Dp = 1200.dp
        val WIDE = 380.dp
        val NARROW = 300.dp
    }
}
