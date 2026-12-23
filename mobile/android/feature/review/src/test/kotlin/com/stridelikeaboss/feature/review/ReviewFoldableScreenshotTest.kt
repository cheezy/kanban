package com.stridelikeaboss.feature.review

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
import com.stridelikeaboss.core.designsystem.testing.clearSheetFocus
import java.util.TimeZone
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * The queue, a review, one of its files and Request changes on a foldable's
 * two displays: the phone's screens on the outer one and the workspace,
 * beside the rail, on the inner one.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ReviewFoldableScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun queueOuterLight() = capture(darkTheme = false, state = QUEUE)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun queueOuterDark() = capture(darkTheme = true, state = QUEUE)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun queueInnerLight() = capture(darkTheme = false, state = QUEUE)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun queueInnerDark() = capture(darkTheme = true, state = QUEUE)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun queueOuterLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = QUEUE)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun queueOuterDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = QUEUE)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET)
    fun queueInnerLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = QUEUE)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET)
    fun queueInnerDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = QUEUE)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun reviewOuterLight() = capture(darkTheme = false, state = REVIEW)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun reviewOuterDark() = capture(darkTheme = true, state = REVIEW)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun reviewInnerLight() = capture(darkTheme = false, state = REVIEW)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun reviewInnerDark() = capture(darkTheme = true, state = REVIEW)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE_REVIEW)
    fun reviewOuterLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = REVIEW)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE_REVIEW)
    fun reviewOuterDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = REVIEW)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET_REVIEW)
    fun reviewInnerLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = REVIEW)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET_REVIEW)
    fun reviewInnerDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = REVIEW)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun fileOuterLight() = capture(darkTheme = false, state = FILE)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun fileOuterDark() = capture(darkTheme = true, state = FILE)

    @Test
    @Config(qualifiers = INNER_TABLET_FILE)
    fun fileInnerLight() = capture(darkTheme = false, state = FILE)

    @Test
    @Config(qualifiers = INNER_TABLET_FILE)
    fun fileInnerDark() = capture(darkTheme = true, state = FILE)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun fileOuterLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = FILE)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun fileOuterDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = FILE)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET_REVIEW)
    fun fileInnerLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = FILE)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET_REVIEW)
    fun fileInnerDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = FILE)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun changesOuterLight() = capture(darkTheme = false, state = CHANGES)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun changesOuterDark() = capture(darkTheme = true, state = CHANGES)

    @Test
    @Config(qualifiers = INNER_TABLET_SHEET)
    fun changesInnerLight() = capture(darkTheme = false, state = CHANGES)

    @Test
    @Config(qualifiers = INNER_TABLET_SHEET)
    fun changesInnerDark() = capture(darkTheme = true, state = CHANGES)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun changesOuterLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = CHANGES)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun changesOuterDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = CHANGES)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET_SHEET)
    fun changesInnerLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = CHANGES)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET_SHEET)
    fun changesInnerDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = CHANGES)

    @OptIn(ExperimentalRoborazziApi::class)
    private fun capture(darkTheme: Boolean, fontScale: Float = 1f, state: @Composable () -> Unit) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) {
                Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface)) { state() }
            }
        }
        compose.waitForIdle()
        compose.clearSheetFocus()
        captureScreenRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    private companion object {
        // The Pixel Fold's displays, the inner one less the 88 dp rail; at 200% tall enough for the whole screen.
        const val OUTER_PHONE = "w411dp-h797dp-420dpi"
        const val INNER_TABLET = "w753dp-h701dp-420dpi"
        const val GERMAN_OUTER_PHONE = "de-w411dp-h2400dp-420dpi"
        const val GERMAN_INNER_TABLET = "de-w753dp-h1600dp-420dpi"

        // Tall enough for the review, and for the file under its spec.
        const val INNER_TABLET_FILE = "w753dp-h2200dp-420dpi"
        const val GERMAN_OUTER_PHONE_REVIEW = "de-w411dp-h4400dp-420dpi"
        const val GERMAN_INNER_TABLET_REVIEW = "de-w753dp-h6400dp-420dpi"

        // The sheet lies over the rail too, so its window is the whole display.
        const val INNER_TABLET_SHEET = "w841dp-h701dp-420dpi"
        const val GERMAN_INNER_TABLET_SHEET = "de-w841dp-h1400dp-420dpi"
        const val LARGEST = 2f
        const val RAIL_WIDTH_DP = 600

        val UTC: TimeZone = TimeZone.getTimeZone("UTC")
        val REVIEWED = Workspaces.picked.review
        val SHOWN = DiffUiState(
            taskId = Reviews.TASK_ID,
            files = Reviews.seatCount.files.sortedBy { file -> !file.flagged },
            filesVersion = Reviews.FILES_VERSION,
            pages = mapOf(Diffs.heex.index to DiffPage(DiffContent(Diffs.heex), NOW))
        )

        val QUEUE: @Composable () -> Unit = {
            if (unfolded()) {
                Workspace(ReviewWorkspaceUiState(placeholder = Workspaces.queue.workspaceText))
            } else {
                val rows = QueuedReviews.all.map { review -> ReviewQueueRow.of(review, NOW) }
                ReviewQueueScreen(Workspaces.queue.copy(rows = rows), onOpen = {}, onRefresh = {}, timeZone = UTC)
            }
        }
        val REVIEW: @Composable () -> Unit = {
            if (unfolded()) Workspace(Workspaces.picked) else PhoneReview()
        }
        val FILE: @Composable () -> Unit = {
            if (unfolded()) {
                Workspace(Workspaces.picked)
            } else {
                DiffScreen(SHOWN, DiffActions({}, {}, {}, {}), timeZone = UTC)
            }
        }
        val CHANGES: @Composable () -> Unit = {
            RequestChangesSheet(
                RequestChangesUiState(
                    target = seatCountTarget(),
                    text = "Move the member query into Organizations.\n\n${Reviews.FAILED_NOTE}"
                ),
                RequestChangesActions({}, {}, {}, {}, {}, {})
            )
        }

        @Composable
        fun unfolded(): Boolean = LocalConfiguration.current.screenWidthDp >= RAIL_WIDTH_DP

        @Composable
        fun Workspace(state: ReviewWorkspaceUiState) {
            ReviewWorkspaceScreen(state, Workspaces.queue, Workspaces.noActions, timeZone = UTC)
        }

        @Composable
        fun PhoneReview() {
            ReviewScreen(
                state = REVIEWED,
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
    }
}
