package com.stridelikeaboss.core.designsystem

import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.component.StatusTone
import com.stridelikeaboss.core.designsystem.component.StrideNotice
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** What TalkBack reads from a notice with an icon, and what its parts do. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h914dp-xxhdpi")
class StrideNoticeTest {
    @get:Rule
    val compose = createComposeRule()

    private val announced = SemanticsMatcher.expectValue(SemanticsProperties.LiveRegion, LiveRegionMode.Polite)

    @Before
    fun checkAccessibility() {
        compose.enableAccessibilityChecks()
    }

    @Test
    fun `a titled notice announces its title, text and detail as one`() {
        var opened = 0
        compose.setContent {
            StrideTheme(darkTheme = false) {
                StrideNotice(
                    text = TEXT,
                    icon = R.drawable.ic_warning,
                    tone = StatusTone.Review,
                    title = TITLE,
                    detail = DETAIL,
                    action = { TextButton(onClick = { opened += 1 }) { Text(ACTION) } }
                )
            }
        }

        compose.onNode(announced and hasText(TITLE) and hasText(TEXT) and hasText(DETAIL)).assertExists()
        compose.onNode(hasClickAction() and hasText(ACTION)).performClick()
        assertEquals(1, opened)
    }

    @Test
    fun `a notice with no title reads only its text`() {
        compose.setContent {
            StrideTheme(darkTheme = false) {
                StrideNotice(text = TEXT, icon = R.drawable.ic_warning, tone = StatusTone.Review)
            }
        }

        compose.onNode(announced and hasText(TEXT)).assertExists()
        compose.onAllNodesWithText(TITLE).assertCountEquals(0)
    }

    @Test
    fun `a closable notice's Close calls back`() {
        var closed = 0
        compose.setContent {
            StrideTheme(darkTheme = false) {
                StrideNotice(
                    text = TEXT,
                    icon = R.drawable.ic_warning,
                    tone = StatusTone.Review,
                    onClose = { closed += 1 },
                    title = TITLE
                )
            }
        }

        compose.onNodeWithText(TITLE, useUnmergedTree = true).assertExists()
        compose.onNodeWithContentDescription("Close").performClick()
        assertEquals(1, closed)
    }

    @Test
    fun `a closable notice reads its title and text as one, apart from its Close`() {
        compose.setContent {
            StrideTheme(darkTheme = false) {
                StrideNotice(
                    text = TEXT,
                    icon = R.drawable.ic_warning,
                    tone = StatusTone.Review,
                    onClose = {},
                    title = TITLE
                )
            }
        }

        compose.onNode(announced and hasText(TITLE) and hasText(TEXT)).assertExists()
        compose.onNode(hasClickAction() and hasText(TEXT)).assertDoesNotExist()
    }

    @Test
    fun `a notice with content reads its title as a heading, apart from the content`() {
        compose.setContent {
            StrideTheme(darkTheme = false) {
                StrideNotice(title = TITLE, icon = R.drawable.ic_warning, tone = StatusTone.Doing) { Text(TEXT) }
            }
        }

        compose.onNode(isHeading() and hasText(TITLE)).assertExists()
        compose.onNode(hasText(TEXT) and hasText(TITLE)).assertDoesNotExist()
        compose.onNodeWithText(TEXT).assertIsDisplayed()
    }

    private companion object {
        const val TITLE = "This change is too large to approve on a phone."
        const val TEXT = "31 files and 2140 changed lines"
        const val DETAIL = "Approve it on a tablet or the web."
        const val ACTION = "Open on the web"
    }
}
