package com.stridelikeaboss.feature.agents

import android.content.Context
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.adaptive.HingeInfo
import androidx.compose.material3.adaptive.Posture
import androidx.compose.material3.adaptive.WindowAdaptiveInfo
import androidx.compose.material3.adaptive.currentWindowAdaptiveInfoV2
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.dp
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme
import java.util.TimeZone
import kotlin.math.roundToInt
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** The status columns: what each holds, how wide each is, and where a hinge puts them. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w1192dp-h800dp-xhdpi")
class StatusListDetailPaneTest {
    @get:Rule
    val compose = createComposeRule()

    private val context: Context = ApplicationProvider.getApplicationContext()
    private var picked by mutableStateOf<Int?>(null)
    private var task by mutableStateOf(false)
    private var gone = 0

    @Test
    fun `the detail asks for a pick until one is made`() {
        show()

        compose.onNode(hasText(context.getString(DesignR.string.agents_detail_empty))).assertIsDisplayed()

        picked = TARGET
        compose.waitForIdle()

        compose.onNodeWithTag(StatusPaneTags.NOTHING_PICKED).assertDoesNotExist()
    }

    @Test
    fun `picking a target shows it in the detail pane`() {
        show()

        compose.onAllNodesWithTag(AgentsTags.TARGET_OPENS)[0].performClick()
        compose.waitForIdle()

        compose.onNodeWithTag(DETAIL).assertIsDisplayed()
        compose.onNodeWithTag(BOARD).assertIsDisplayed()
        compose.onNode(hasText(context.getString(DesignR.string.target_risk_heading))).assertIsDisplayed()
    }

    @Test
    fun `no row of the board reads as selected once a target is picked`() {
        picked = TARGET
        show()

        compose.onAllNodes(
            SemanticsMatcher.keyIsDefined(SemanticsProperties.Selected) and
                hasTestTag(AgentsTags.TARGET_OPENS) and hasAnyAncestor(hasTestTag(BOARD))
        ).assertCountEquals(0)
    }

    @Test
    fun `the board is 300 dp and the detail the rest, past a 1 dp line`() {
        picked = TARGET
        show()

        assertEquals(listOf(0 to 300, 301 to 1192), listOf(BOARD, DETAIL).map(::edges))
    }

    @Test
    fun `a task takes the detail's place and all its width, with the board where it was`() {
        picked = TARGET
        task = true
        show()

        compose.onNodeWithTag(DETAIL).assertDoesNotExist()
        assertEquals(listOf(0 to 300, 301 to 1192), listOf(BOARD, EXTRA).map(::edges))
    }

    @Test
    fun `closing the task shows the detail again`() {
        picked = TARGET
        task = true
        show()

        task = false
        compose.waitForIdle()

        compose.onNodeWithTag(DETAIL).assertIsDisplayed()
        compose.onNodeWithTag(EXTRA).assertDoesNotExist()
    }

    @Test
    @Config(qualifiers = "w512dp-h900dp-xhdpi")
    fun `beside the rail of a 600 dp window the board and the detail share the width`() {
        picked = TARGET
        show()

        assertEquals(listOf(0 to 255, 256 to 512), listOf(BOARD, DETAIL).map(::edges))
    }

    @Test
    @Config(qualifiers = "w512dp-h900dp-xhdpi")
    fun `a task keeps half the narrowest window`() {
        picked = TARGET
        task = true
        show()

        assertEquals(listOf(0 to 255, 256 to 512), listOf(BOARD, EXTRA).map(::edges))
    }

    @Test
    fun `at a half-open hinge the board ends at the fold and the detail starts after it`() {
        picked = TARGET
        show { Posture(hingeList = listOf(hinge(flat = false))) }

        assertEquals(listOf(0 to 585, 606 to 1192), listOf(BOARD, DETAIL).map(::edges))
    }

    @Test
    fun `a flat fold that hides nothing leaves the board its 300 dp`() {
        picked = TARGET
        show { Posture(hingeList = listOf(hinge(flat = true))) }

        assertEquals(listOf(0 to 300, 301 to 1192), listOf(BOARD, DETAIL).map(::edges))
    }

    @Test
    fun `opening the hinge flat keeps the same board on screen`() {
        var flat by mutableStateOf(false)
        picked = TARGET
        show { Posture(hingeList = listOf(hinge(flat))) }

        flat = true
        compose.waitForIdle()

        assertEquals(0 to 300, edges(BOARD))
        assertEquals(0, gone)
    }

    private fun show(posture: @Composable () -> Posture = { Posture() }) {
        compose.setContent {
            StrideTheme {
                StatusListDetailPane(
                    adaptiveInfo = WindowAdaptiveInfo(currentWindowAdaptiveInfoV2().windowSizeClass, posture()),
                    list = {
                        DisposableEffect(Unit) { onDispose { gone += 1 } }
                        Box(Modifier.fillMaxSize().testTag(BOARD)) { Board() }
                    },
                    detail = picked?.let { targetId ->
                        @Composable {
                            Box(Modifier.fillMaxSize().testTag(DETAIL)) {
                                TargetScreen(
                                    state = TargetDetails.state(TargetDetails.atRisk).copy(targetId = targetId),
                                    actions = TargetActions(),
                                    timeZone = UTC
                                )
                            }
                        }
                    },
                    extra = if (task) ({ Box(Modifier.fillMaxSize().testTag(EXTRA)) }) else null
                )
            }
        }
    }

    @Composable
    private fun Board() {
        AgentsScreen(
            state = Agents.state(side = AgentsSide.TARGETS),
            targets = TargetsUiState(
                rows = Targets.all.map(TargetRowContent::of),
                fetchedAt = Targets.fetchedAt,
                hasAnswer = true
            ),
            goals = Goals.counting(open = 1),
            actions = AgentsActions(onOpenTarget = { picked = TARGET }),
            timeZone = UTC
        )
    }

    /** A vertical fold in the middle of the window, 20 dp wide while half open. */
    @Composable
    private fun hinge(flat: Boolean): HingeInfo = with(LocalDensity.current) {
        HingeInfo(
            bounds = Rect(586.dp.toPx(), 0f, 606.dp.toPx(), 800.dp.toPx()),
            isFlat = flat,
            isVertical = true,
            isSeparating = !flat,
            isOccluding = false
        )
    }

    private fun edges(tag: String): Pair<Int, Int> =
        compose.onNodeWithTag(tag).getUnclippedBoundsInRoot().let { bounds ->
            bounds.left.value.roundToInt() to bounds.right.value.roundToInt()
        }

    private companion object {
        const val TARGET = 31
        const val BOARD = "board"
        const val DETAIL = "detail"
        const val EXTRA = "extra"
        val UTC: TimeZone = TimeZone.getTimeZone("UTC")
    }
}
