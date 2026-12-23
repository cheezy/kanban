package com.stridelikeaboss.feature.review

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.MotionDurationScale
import androidx.compose.ui.test.ComposeUiTestConfig
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.StrideTheme
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** The diff's paging with Android's Remove animations on, whose duration scale is 0. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h2000dp-xxhdpi")
class RemovedAnimationsTest {
    @get:Rule
    val compose = createComposeRule(
        ComposeUiTestConfig(
            effectContext = object : MotionDurationScale {
                override val scaleFactor = 0f
            }
        )
    )

    private var state by mutableStateOf(SHOWN)
    private val settled = mutableListOf<Int>()

    @Test
    fun `Next file shows the next file at once`() {
        show()

        compose.mainClock.autoAdvance = false
        compose.onNodeWithTag(DiffTags.NEXT).performClick()
        repeat(FRAMES) { compose.mainClock.advanceTimeByFrame() }

        compose.onNodeWithText("2 of 6").assertIsDisplayed()
        assertEquals(1, settled.last())
    }

    @Test
    fun `Previous file goes back to the file before it at once`() {
        show()
        compose.onNodeWithTag(DiffTags.NEXT).performClick()
        compose.waitForIdle()

        compose.mainClock.autoAdvance = false
        compose.onNodeWithTag(DiffTags.PREVIOUS).performClick()
        repeat(FRAMES) { compose.mainClock.advanceTimeByFrame() }

        compose.onNodeWithText("1 of 6").assertIsDisplayed()
        assertEquals(0, settled.last())
    }

    private fun show() {
        compose.setContent {
            StrideTheme(darkTheme = false) {
                DiffScreen(
                    state,
                    DiffActions(
                        onBack = {},
                        onNext = { state = state.copy(page = state.page + 1) },
                        onPrevious = { state = state.copy(page = state.page - 1) },
                        onShowPage = { page -> settled += page }
                    ),
                    timeZone = TimeZone.getTimeZone("UTC")
                )
            }
        }
        compose.waitForIdle()
    }

    private companion object {
        /** Far fewer than the pager's animation takes. */
        const val FRAMES = 6
        val SHOWN = DiffUiState(
            taskId = Reviews.TASK_ID,
            files = Reviews.seatCount.files.sortedBy { file -> !file.flagged },
            filesVersion = Reviews.FILES_VERSION,
            pages = Reviews.seatCount.files.mapNotNull { file -> file.index }
                .associateWith { index -> DiffPage(DiffContent(Diffs.of(index)), NOW) }
        )
    }
}
