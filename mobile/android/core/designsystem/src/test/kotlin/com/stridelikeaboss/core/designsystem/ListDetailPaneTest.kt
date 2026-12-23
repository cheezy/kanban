package com.stridelikeaboss.core.designsystem

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.adaptive.HingeInfo
import androidx.compose.material3.adaptive.Posture
import androidx.compose.material3.adaptive.WindowAdaptiveInfo
import androidx.compose.material3.adaptive.currentWindowAdaptiveInfoV2
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.component.ListDetailPane
import kotlin.math.roundToInt
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config

/** Where a list and its detail lie, which the Agents and Review destinations share. */
@RunWith(AndroidJUnit4::class)
@Config(qualifiers = "w1192dp-h800dp-xhdpi")
class ListDetailPaneTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun `the list is 300 dp and the detail the rest past a 1 dp line`() {
        show()

        assertEquals(listOf(0 to 300, 301 to 1192), listOf(LIST, DETAIL).map(::edges))
    }

    @Test
    @Config(qualifiers = "w512dp-h900dp-xhdpi")
    fun `a narrow window is shared in halves`() {
        show()

        assertEquals(listOf(0 to 255, 256 to 512), listOf(LIST, DETAIL).map(::edges))
    }

    @Test
    fun `the extra pane takes the detail's place`() {
        show(extra = { Box(Modifier.fillMaxSize().testTag(EXTRA)) })

        compose.onNodeWithTag(DETAIL).assertDoesNotExist()
        assertEquals(listOf(0 to 300, 301 to 1192), listOf(LIST, EXTRA).map(::edges))
    }

    @Test
    fun `at a half-open hinge each pane keeps to its side`() {
        show { Posture(hingeList = listOf(halfOpenHinge())) }

        assertEquals(listOf(0 to 585, 606 to 1192), listOf(LIST, DETAIL).map(::edges))
    }

    @Test
    @Config(qualifiers = "w701dp-h841dp-420dpi")
    fun `half open on a table the list stays beside its detail`() {
        show { Posture(isTabletop = true, hingeList = listOf(tableHinge())) }

        assertEquals(listOf(0 to 300, 301 to 701), listOf(LIST, DETAIL).map(::edges))
        assertEquals(841, compose.onNodeWithTag(DETAIL).getUnclippedBoundsInRoot().bottom.value.roundToInt())
    }

    private fun show(extra: (@Composable () -> Unit)? = null, posture: @Composable () -> Posture = { Posture() }) {
        compose.setContent {
            StrideTheme {
                ListDetailPane(
                    list = { Box(Modifier.fillMaxSize().testTag(LIST)) },
                    detail = { Box(Modifier.fillMaxSize().testTag(DETAIL)) },
                    extra = extra,
                    adaptiveInfo = WindowAdaptiveInfo(currentWindowAdaptiveInfoV2().windowSizeClass, posture())
                )
            }
        }
    }

    /** A vertical fold in the middle of the window, 20 dp wide. */
    @Composable
    private fun halfOpenHinge(): HingeInfo = with(LocalDensity.current) {
        HingeInfo(
            bounds = Rect(586.dp.toPx(), 0f, 606.dp.toPx(), 800.dp.toPx()),
            isFlat = false,
            isVertical = true,
            isSeparating = true,
            isOccluding = false
        )
    }

    /** The Pixel Fold's fold once its inner display stands upright: across the window, with no width. */
    @Composable
    private fun tableHinge(): HingeInfo = with(LocalDensity.current) {
        HingeInfo(
            bounds = Rect(0f, 420.dp.toPx(), 701.dp.toPx(), 420.dp.toPx()),
            isFlat = false,
            isVertical = false,
            isSeparating = true,
            isOccluding = false
        )
    }

    private fun edges(tag: String): Pair<Int, Int> =
        compose.onNodeWithTag(tag).getUnclippedBoundsInRoot().let { bounds ->
            bounds.left.value.roundToInt() to bounds.right.value.roundToInt()
        }

    private companion object {
        const val LIST = "list"
        const val DETAIL = "detail"
        const val EXTRA = "extra"
    }
}
