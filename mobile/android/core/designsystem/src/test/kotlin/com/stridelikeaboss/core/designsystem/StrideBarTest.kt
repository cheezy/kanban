package com.stridelikeaboss.core.designsystem

import androidx.compose.foundation.layout.Column
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.test.assertHeightIsEqualTo
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertWidthIsEqualTo
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.component.StrideBackButton
import com.stridelikeaboss.core.designsystem.component.StrideBarTitle
import com.stridelikeaboss.core.designsystem.component.strideBarColors
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** The parts of a top bar that the shell and Settings share. */
@RunWith(AndroidJUnit4::class)
class StrideBarTest {
    @get:Rule
    val compose = createComposeRule()

    private var backs = 0

    @Test
    fun `the back arrow is named, laid out at 48 dp and goes back`() {
        show { StrideBackButton("Back to Now", onClick = { backs += 1 }) }
        compose.onNodeWithContentDescription("Back to Now")
            .assertWidthIsEqualTo(48.dp)
            .assertHeightIsEqualTo(48.dp)
            .performClick()

        assertEquals(1, backs)
    }

    @Test
    fun `a back arrow that is off goes nowhere`() {
        show { StrideBackButton("Back to Now", onClick = { backs += 1 }, enabled = false) }
        compose.onNodeWithContentDescription("Back to Now").assertIsNotEnabled().performClick()

        assertEquals(0, backs)
    }

    @Test
    fun `a title is a heading and stands 4 dp further in after a back arrow`() {
        show {
            Column {
                StrideBarTitle("Now", afterBack = false)
                StrideBarTitle("Settings", afterBack = true)
            }
        }

        compose.onNode(hasText("Settings") and isHeading()).assertExists()
        assertEquals(
            4.dp,
            compose.onNodeWithText("Settings").getUnclippedBoundsInRoot().left -
                compose.onNodeWithText("Now").getUnclippedBoundsInRoot().left
        )
    }

    @OptIn(ExperimentalMaterial3Api::class)
    @Test
    fun `a bar takes its container and draws its icons in ink-2`() {
        val read = mutableListOf<Color>()
        show {
            val colors = strideBarColors(StrideTheme.colors.surfaceSunken)
            read += listOf(colors.containerColor, colors.navigationIconContentColor, colors.actionIconContentColor)
        }
        compose.waitForIdle()

        val light = StrideColors.Light
        assertEquals(listOf(light.surfaceSunken, light.ink2, light.ink2), read)
    }

    private fun show(content: @Composable () -> Unit) {
        compose.setContent { StrideTheme(darkTheme = false) { content() } }
    }
}
