package com.stridelikeaboss.feature.agents

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.testing.StrideRoborazzi
import java.util.TimeZone
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * Agents, Targets, Goals, a target and a goal on a foldable's two displays:
 * one at a time on the outer one, and in the status columns beside the rail
 * on the inner one.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class AgentsFoldableScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun agentsOuterLight() = capture(darkTheme = false, state = AGENTS)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun agentsOuterDark() = capture(darkTheme = true, state = AGENTS)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun agentsInnerLight() = capture(darkTheme = false, state = AGENTS)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun agentsInnerDark() = capture(darkTheme = true, state = AGENTS)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun agentsOuterLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = AGENTS)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun agentsOuterDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = AGENTS)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET)
    fun agentsInnerLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = AGENTS)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET)
    fun agentsInnerDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = AGENTS)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun targetsOuterLight() = capture(darkTheme = false, state = TARGETS)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun targetsOuterDark() = capture(darkTheme = true, state = TARGETS)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun targetsInnerLight() = capture(darkTheme = false, state = TARGETS)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun targetsInnerDark() = capture(darkTheme = true, state = TARGETS)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun targetsOuterLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = TARGETS)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun targetsOuterDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = TARGETS)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET)
    fun targetsInnerLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = TARGETS)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET)
    fun targetsInnerDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = TARGETS)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun goalsOuterLight() = capture(darkTheme = false, state = GOALS)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun goalsOuterDark() = capture(darkTheme = true, state = GOALS)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun goalsInnerLight() = capture(darkTheme = false, state = GOALS)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun goalsInnerDark() = capture(darkTheme = true, state = GOALS)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun goalsOuterLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = GOALS)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun goalsOuterDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = GOALS)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET)
    fun goalsInnerLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = GOALS)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET)
    fun goalsInnerDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = GOALS)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun targetOuterLight() = capture(darkTheme = false, state = TARGET)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun targetOuterDark() = capture(darkTheme = true, state = TARGET)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun targetInnerLight() = capture(darkTheme = false, state = TARGET)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun targetInnerDark() = capture(darkTheme = true, state = TARGET)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun targetOuterLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = TARGET)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun targetOuterDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = TARGET)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET)
    fun targetInnerLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = TARGET)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET)
    fun targetInnerDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = TARGET)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun goalOuterLight() = capture(darkTheme = false, state = GOAL)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun goalOuterDark() = capture(darkTheme = true, state = GOAL)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun goalInnerLight() = capture(darkTheme = false, state = GOAL)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun goalInnerDark() = capture(darkTheme = true, state = GOAL)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun goalOuterLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = GOAL)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun goalOuterDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = GOAL)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET)
    fun goalInnerLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = GOAL)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET)
    fun goalInnerDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = GOAL)

    @OptIn(ExperimentalRoborazziApi::class)
    private fun capture(darkTheme: Boolean, fontScale: Float = 1f, state: @Composable () -> Unit) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) {
                Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface)) { state() }
            }
        }
        compose.waitForIdle()
        captureScreenRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    private companion object {
        // The Pixel Fold's displays, the inner one less the 88 dp rail; at 200% tall enough for the whole screen.
        const val OUTER_PHONE = "w411dp-h797dp-420dpi"
        const val INNER_TABLET = "w753dp-h701dp-420dpi"
        const val GERMAN_OUTER_PHONE = "de-w411dp-h2400dp-420dpi"
        const val GERMAN_INNER_TABLET = "de-w753dp-h3000dp-420dpi"
        const val LARGEST = 2f
        const val RAIL_WIDTH_DP = 600

        val UTC: TimeZone = TimeZone.getTimeZone("UTC")
        val AGENTS: @Composable () -> Unit = { Side(AgentsSide.AGENTS) }
        val TARGETS: @Composable () -> Unit = { Side(AgentsSide.TARGETS) }
        val GOALS: @Composable () -> Unit = { Side(AgentsSide.GOALS) }
        val TARGET: @Composable () -> Unit = {
            Picked(AgentsSide.TARGETS) {
                TargetScreen(TargetDetails.state(TargetDetails.atRisk), TargetActions(), timeZone = UTC)
            }
        }
        val GOAL: @Composable () -> Unit = {
            Picked(AgentsSide.GOALS) {
                GoalScreen(GoalDetails.state(GoalDetails.seats), GoalActions(), timeZone = UTC)
            }
        }

        @Composable
        fun unfolded(): Boolean = LocalConfiguration.current.screenWidthDp >= RAIL_WIDTH_DP

        /** The list of [side], with no target or goal picked beside it. */
        @Composable
        fun Side(side: AgentsSide) {
            if (unfolded()) StatusListDetailPane({ Board(side) }, detail = null, extra = null) else Board(side)
        }

        /** What was picked from [side]'s list, beside it once unfolded. */
        @Composable
        fun Picked(side: AgentsSide, detail: @Composable () -> Unit) {
            if (unfolded()) StatusListDetailPane({ Board(side) }, detail, extra = null) else detail()
        }

        @Composable
        fun Board(side: AgentsSide) {
            AgentsScreen(
                state = Agents.state(side = side),
                targets = TargetsUiState(
                    rows = Targets.all.map(TargetRowContent::of),
                    fetchedAt = Targets.fetchedAt,
                    hasAnswer = true
                ),
                goals = Goals.state(goals = Goals.open),
                actions = AgentsActions(),
                timeZone = UTC
            )
        }
    }
}
