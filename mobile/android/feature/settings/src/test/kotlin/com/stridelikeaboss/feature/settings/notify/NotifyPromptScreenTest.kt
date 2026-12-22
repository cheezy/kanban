package com.stridelikeaboss.feature.settings.notify

import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher.Companion.expectValue
import androidx.compose.ui.test.SemanticsMatcher.Companion.keyIsDefined
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.data.NotifyMode
import com.stridelikeaboss.core.designsystem.StrideTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** What the prompt reads as in its states, and what its controls send. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h914dp-xxhdpi")
class NotifyPromptScreenTest {
    @get:Rule
    val compose = createComposeRule()

    private val sent = mutableListOf<Any>()

    @Before
    fun checks() {
        compose.enableAccessibilityChecks()
    }

    @Test
    fun `the prompt reads its title as a heading and promises what a notification is for`() {
        show(ASK)

        compose.onNode(isHeading() and hasText("Hear about it when work is waiting on you")).assertIsDisplayed()
        compose.onNodeWithText("Nothing is approved from a notification.", substring = true).assertIsDisplayed()
    }

    @Test
    fun `the examples are one picture to TalkBack and no notification of its own`() {
        show(ASK)

        compose.onNodeWithContentDescription("Three example notifications").assertIsDisplayed()
        compose.onAllNodes(hasText("W2701", substring = true)).assertCountEquals(0)
        compose.onAllNodes(hasText("Holds up 3 tasks")).assertCountEquals(0)
    }

    @Test
    fun `the two answers are one group of radio buttons with the chosen one selected`() {
        show(ASK)

        compose.onNode(radio("Only when it blocks something")).assertIsSelected().assertHeightIsAtLeast(56.dp)
        compose.onNode(radio("Every event")).assertIsNotSelected().assertHeightIsAtLeast(56.dp)
        compose.onAllNodes(keyIsDefined(SemanticsProperties.SelectableGroup)).assertCountEquals(1)
    }

    @Test
    fun `a tap on an answer sends it`() {
        show(ASK)
        compose.onNode(radio("Every event")).performClick()
        compose.onNode(radio("Only when it blocks something")).performClick()

        assertEquals(listOf(NotifyMode.EVERY, NotifyMode.DECISIONS), sent)
    }

    @Test
    fun `quiet hours are one switch that names its hours and zone`() {
        show(ASK)

        compose.onNodeWithTag(NotifyTags.QUIET_HOURS).assertIsOn().assertHeightIsAtLeast(56.dp)
        compose.onNode(
            expectValue(SemanticsProperties.Role, Role.Switch) and hasText("Quiet hours") and
                hasText("United Kingdom Time", substring = true)
        ).performClick()

        assertEquals(listOf(false), sent)
    }

    @Test
    fun `quiet hours that are off read as off and turn on`() {
        show(ASK.copy(pickedQuietHours = false))
        compose.onNodeWithTag(NotifyTags.QUIET_HOURS).assertIsOff().performClick()

        assertEquals(listOf(true), sent)
    }

    @Test
    fun `Turn on and Not now send their own answers and are 48 dp targets`() {
        show(ASK)
        compose.onNodeWithTag(NotifyTags.TURN_ON).assertHeightIsAtLeast(52.dp).performClick()
        compose.onNodeWithTag(NotifyTags.NOT_NOW).assertHeightIsAtLeast(44.dp).performClick()

        assertEquals(listOf("turn on", "not now"), sent)
        val touch = compose.onNodeWithTag(NotifyTags.NOT_NOW).fetchSemanticsNode().touchBoundsInRoot.height
        assertTrue(touch >= with(compose.density) { 48.dp.toPx() })
    }

    @Test
    fun `no notice shows before a save fails`() {
        show(ASK)

        compose.onAllNodes(hasText("Your choices weren't saved. Check your connection and try again."))
            .assertCountEquals(0)
    }

    @Test
    fun `a failed save says so above Turn on and can be closed`() {
        show(ASK.copy(saveFailed = true))
        val notice = compose.onNodeWithText("Your choices weren't saved. Check your connection and try again.")
        notice.assertIsDisplayed()
        val turnOn = compose.onNodeWithTag(NotifyTags.TURN_ON).assertIsEnabled()
        assertTrue(notice.getUnclippedBoundsInRoot().bottom <= turnOn.getUnclippedBoundsInRoot().top)
        compose.onNodeWithContentDescription("Close").performClick()

        assertEquals(listOf("close"), sent)
    }

    @Test
    fun `nothing answers while the choices are saved`() {
        show(ASK.copy(step = NotifyStep.SAVING))

        compose.onNodeWithTag(NotifyTags.TURN_ON).assertIsNotEnabled()
        compose.onNodeWithTag(NotifyTags.NOT_NOW).assertIsNotEnabled()
        compose.onNodeWithTag(NotifyTags.QUIET_HOURS).assertIsNotEnabled()
        compose.onNode(radio("Every event")).assertIsNotEnabled()
    }

    @Test
    @Config(qualifiers = "w360dp-h640dp-xxhdpi")
    fun `the buttons stay in view on a short phone at the default text size`() {
        show(ASK)

        compose.onNodeWithTag(NotifyTags.TURN_ON).assertIsDisplayed()
        compose.onNodeWithTag(NotifyTags.NOT_NOW).assertIsDisplayed()
    }

    @Test
    fun `the buttons follow the choices at the largest text size and scroll into view`() {
        RuntimeEnvironment.setFontScale(2f)
        show(ASK)

        val held = compose.onNodeWithText("Updates held in quiet hours", substring = true)
        val turnOn = compose.onNodeWithTag(NotifyTags.TURN_ON)
        assertTrue(turnOn.getUnclippedBoundsInRoot().top >= held.getUnclippedBoundsInRoot().bottom)
        compose.onNodeWithTag(NotifyTags.NOT_NOW).performScrollTo().assertIsDisplayed()
    }

    @Test
    fun `the buttons are pinned under one and a half times the text size and not from there`() {
        assertEquals(
            listOf(true, true, false, false),
            listOf(1f, 1.49f, 1.5f, 2f).map { scale -> NotifyPromptLayout.pinsButtons(scale) }
        )
    }

    @Test
    @Config(qualifiers = "w1280dp-h800dp-xhdpi")
    fun `the prompt is a centred column on a tablet`() {
        show(ASK)
        val button = compose.onNodeWithTag(NotifyTags.TURN_ON).getUnclippedBoundsInRoot()

        assertEquals(600f, (button.right - button.left).value, 1f)
        assertEquals(640f, ((button.right + button.left) / 2).value, 1f)
    }

    private fun radio(title: String) = expectValue(SemanticsProperties.Role, Role.RadioButton) and hasText(title)

    private fun show(state: NotifyPromptUiState) {
        compose.setContent {
            StrideTheme(darkTheme = false) {
                NotifyPromptScreen(
                    state,
                    NotifyPromptActions(
                        choose = { mode -> sent += mode },
                        setQuietHours = { on -> sent += on },
                        turnOn = { sent += "turn on" },
                        notNow = { sent += "not now" },
                        closeNotice = { sent += "close" }
                    )
                )
            }
        }
    }

    private companion object {
        val ASK = NotifyPromptUiState(deviceZone = "Europe/London")
    }
}
