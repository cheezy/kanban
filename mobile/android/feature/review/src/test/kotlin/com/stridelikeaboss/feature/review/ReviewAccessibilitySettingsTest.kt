package com.stridelikeaboss.feature.review

import androidx.compose.runtime.Composable
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.testing.BoldText
import com.stridelikeaboss.core.designsystem.testing.brokenWords
import com.stridelikeaboss.core.designsystem.testing.cutTexts
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * The review, its diff and Request changes with the largest text, the largest
 * display size and Bold text: no text is cut off, no word breaks without a
 * hyphen, and every button stays a target the person can reach.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ReviewAccessibilitySettingsTest {
    @get:Rule
    val compose = createComposeRule()

    private val pressed = mutableListOf<String>()

    @Test
    @Config(qualifiers = "de-$PHONE")
    fun `a German review at the largest text is whole`() {
        largestText()
        show { Review() }

        assertWhole()
    }

    @Test
    @Config(qualifiers = "ja-$PHONE")
    fun `a Japanese review at the largest text is whole`() {
        largestText()
        show { Review() }

        assertWhole()
    }

    @Test
    @Config(qualifiers = "de-$LARGEST_DISPLAY")
    fun `a German review at the largest text and display size is whole`() {
        largestText()
        show { Review() }

        assertWhole()
    }

    @Test
    @Config(qualifiers = "de-$LARGEST_DISPLAY")
    fun `a German diff at the largest text and display size keeps three whole 48 dp buttons`() {
        largestText()
        show { Diff() }

        for (tag in DIFF_BUTTONS) compose.onNodeWithTag(tag).assertIsDisplayed().assertHeightIsAtLeast(48.dp)
        assertWhole()
    }

    @Test
    @Config(qualifiers = "ja-$PHONE")
    fun `a Japanese diff at the largest text keeps three whole buttons`() {
        largestText()
        show { Diff() }

        for (tag in DIFF_BUTTONS) compose.onNodeWithTag(tag).assertIsDisplayed()
        assertWhole()
    }

    @Test
    @Config(qualifiers = PHONE)
    fun `with bold text a diff's buttons keep their words and their 48 dp`() {
        show { BoldText { Diff() } }

        for (tag in DIFF_BUTTONS) compose.onNodeWithTag(tag).assertHeightIsAtLeast(48.dp)
        assertWhole()
    }

    @Test
    @Config(qualifiers = "de-$PHONE")
    fun `with bold text a German review at the largest text is whole`() {
        largestText()
        show { BoldText { Review() } }

        assertWhole()
    }

    @Test
    @Config(qualifiers = "de-w320dp-h480dp-xxhdpi")
    fun `Request changes at the largest text and display size keeps Cancel and Send in the window`() {
        largestText()
        show { Changes() }

        compose.onNodeWithTag(ReviewTags.CHANGES_CANCEL).assertIsDisplayed().performClick()
        compose.onNodeWithTag(ReviewTags.CHANGES_SEND).assertIsDisplayed().performClick()

        assertEquals(listOf("cancel", "send"), pressed)
    }

    @Test
    @Config(qualifiers = "de-$PHONE")
    fun `Request changes in German at the largest text is whole`() {
        largestText()
        show { Changes() }

        assertWhole()
    }

    @Composable
    private fun Review() {
        ReviewScreen(
            state = ReviewUiState(
                taskId = Reviews.TASK_ID,
                review = ReviewContent(Reviews.seatCount),
                fetchedAt = NOW,
                now = NOW
            ),
            onOpenFile = {},
            onReload = {},
            onDecide = {},
            onDismissProblem = {},
            onDismissPlan = {},
            onNext = {},
            onSeePlans = {},
            onOpenOnWeb = {},
            timeZone = UTC
        )
    }

    @Composable
    private fun Diff() {
        val state = DiffUiState(
            taskId = Reviews.TASK_ID,
            files = Reviews.seatCount.files.sortedBy { file -> !file.flagged },
            filesVersion = Reviews.FILES_VERSION,
            pages = mapOf(Diffs.heex.index to DiffPage(DiffContent(Diffs.heex), NOW))
        )
        DiffScreen(state, DiffActions({}, {}, {}, {}), timeZone = UTC)
    }

    @Composable
    private fun Changes() {
        RequestChangesSheet(
            RequestChangesUiState(target = seatCountTarget(), text = Reviews.FAILED_NOTE),
            RequestChangesActions(
                onType = {},
                onAdd = {},
                onSend = { pressed += "send" },
                onDismiss = { pressed += "cancel" },
                onDismissPlan = {},
                onSeePlans = {}
            )
        )
    }

    private fun largestText() = RuntimeEnvironment.setFontScale(2f)

    private fun show(content: @Composable () -> Unit) {
        compose.setContent { StrideTheme(darkTheme = false) { content() } }
        compose.waitForIdle()
    }

    private fun assertWhole() {
        assertTrue(compose.cutTexts().toString(), compose.cutTexts().isEmpty())
        assertTrue(compose.brokenWords().toString(), compose.brokenWords().isEmpty())
    }

    private companion object {
        /** Tall enough that a whole screen is composed. */
        const val PHONE = "w411dp-h6000dp-xxhdpi"

        /** The Pixel 7's width at its largest display size. */
        const val LARGEST_DISPLAY = "w320dp-h8000dp-xxhdpi"
        val DIFF_BUTTONS = listOf(DiffTags.BACK, DiffTags.PREVIOUS, DiffTags.NEXT)
        val UTC: TimeZone = TimeZone.getTimeZone("UTC")
    }
}
