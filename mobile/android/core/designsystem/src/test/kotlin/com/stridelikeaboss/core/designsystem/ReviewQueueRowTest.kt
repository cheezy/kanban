package com.stridelikeaboss.core.designsystem

import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isSelected
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.component.ReviewQueueRow
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** The queue's picked row, which the review workspace draws beside the review it shows. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h914dp-xxhdpi")
class ReviewQueueRowTest {
    @get:Rule
    val compose = createComposeRule()

    private var orangeSoft = Color.Unspecified

    @Test
    fun `the picked row is orange-soft in light`() {
        show(darkTheme = false) { ReviewQueueRow(SharedComponentSamples.queued, selected = true) }

        assertEquals(orangeSoft, middleOfTheLeftSide())
    }

    @Test
    fun `the picked row is orange-soft in dark`() {
        show(darkTheme = true) { ReviewQueueRow(SharedComponentSamples.queued, selected = true) }

        assertEquals(orangeSoft, middleOfTheLeftSide())
    }

    @Test
    fun `a row not picked has no fill and is not read as selected`() {
        show(darkTheme = false) { ReviewQueueRow(SharedComponentSamples.queued) }

        assertNotEquals(orangeSoft, middleOfTheLeftSide())
        compose.onAllNodes(isSelected()).assertCountEquals(0)
    }

    @Test
    fun `the picked row is read as selected with its title and still opens its review`() {
        var opened = 0
        show(darkTheme = false) {
            ReviewQueueRow(SharedComponentSamples.queued, selected = true, onClick = { opened += 1 })
        }

        compose.onNode(
            isSelected() and hasText(SharedComponentSamples.queued.title) and hasClickAction()
        ).performClick()

        assertEquals(1, opened)
    }

    private fun show(darkTheme: Boolean, row: @Composable () -> Unit) {
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) {
                orangeSoft = MaterialTheme.colorScheme.primaryContainer
                row()
            }
        }
    }

    /** The colour 12 dp in from the row's left edge, inside the picked card and left of its text. */
    private fun middleOfTheLeftSide(): Color {
        val image = compose.onRoot().captureToImage().toPixelMap()
        return image[CARD_X * PIXELS_PER_DP, CARD_Y * PIXELS_PER_DP]
    }

    private companion object {
        const val PIXELS_PER_DP = 3
        const val CARD_X = 12
        const val CARD_Y = 60
    }
}
