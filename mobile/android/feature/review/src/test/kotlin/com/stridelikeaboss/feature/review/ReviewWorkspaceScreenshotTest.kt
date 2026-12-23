package com.stridelikeaboss.feature.review

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onRoot
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.captureRoboImage
import com.stridelikeaboss.core.data.ReviewConflict
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.testing.StrideRoborazzi
import java.time.Duration
import java.time.Instant
import java.util.TimeZone
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * The workspace in light and dark at 100% and 200% font scale, as the
 * AndroidTabletReview board draws it beside the rail, and in the narrowest
 * window with a rail, where the spec sits above the file: a review to decide
 * and one being approved, its notices and problems, offline, and what stands
 * in for one that is not there.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ReviewWorkspaceScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = TABLET)
    fun pickedTabletLight() = capture(darkTheme = false, state = PICKED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun pickedTabletLightLargestText() = capture(darkTheme = false, state = PICKED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun pickedTabletDark() = capture(darkTheme = true, state = PICKED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun pickedTabletDarkLargestText() = capture(darkTheme = true, state = PICKED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = NARROWEST)
    fun pickedNarrowestLight() = capture(darkTheme = false, state = PICKED)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun pickedNarrowestLightLargestText() = capture(darkTheme = false, state = PICKED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = NARROWEST)
    fun pickedNarrowestDark() = capture(darkTheme = true, state = PICKED)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun pickedNarrowestDarkLargestText() = capture(darkTheme = true, state = PICKED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun decidedTabletLight() = capture(darkTheme = false, state = DECIDED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun decidedTabletLightLargestText() = capture(darkTheme = false, state = DECIDED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun decidedTabletDark() = capture(darkTheme = true, state = DECIDED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun decidedTabletDarkLargestText() = capture(darkTheme = true, state = DECIDED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = NARROWEST)
    fun decidedNarrowestLight() = capture(darkTheme = false, state = DECIDED)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun decidedNarrowestLightLargestText() = capture(darkTheme = false, state = DECIDED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = NARROWEST)
    fun decidedNarrowestDark() = capture(darkTheme = true, state = DECIDED)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun decidedNarrowestDarkLargestText() = capture(darkTheme = true, state = DECIDED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun elsewhereTabletLight() = capture(darkTheme = false, state = ELSEWHERE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun elsewhereTabletLightLargestText() = capture(darkTheme = false, state = ELSEWHERE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun elsewhereTabletDark() = capture(darkTheme = true, state = ELSEWHERE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun elsewhereTabletDarkLargestText() = capture(darkTheme = true, state = ELSEWHERE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = NARROWEST)
    fun elsewhereNarrowestLight() = capture(darkTheme = false, state = ELSEWHERE)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun elsewhereNarrowestLightLargestText() = capture(darkTheme = false, state = ELSEWHERE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = NARROWEST)
    fun elsewhereNarrowestDark() = capture(darkTheme = true, state = ELSEWHERE)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun elsewhereNarrowestDarkLargestText() = capture(darkTheme = true, state = ELSEWHERE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun emptyTabletLight() = capture(darkTheme = false, state = EMPTY)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun emptyTabletLightLargestText() = capture(darkTheme = false, state = EMPTY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun emptyTabletDark() = capture(darkTheme = true, state = EMPTY)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun emptyTabletDarkLargestText() = capture(darkTheme = true, state = EMPTY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = NARROWEST)
    fun emptyNarrowestLight() = capture(darkTheme = false, state = EMPTY)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun emptyNarrowestLightLargestText() = capture(darkTheme = false, state = EMPTY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = NARROWEST)
    fun emptyNarrowestDark() = capture(darkTheme = true, state = EMPTY)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun emptyNarrowestDarkLargestText() = capture(darkTheme = true, state = EMPTY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = NARROWEST)
    fun loadingNarrowestLight() = capture(darkTheme = false, state = LOADING)

    @Test
    @Config(qualifiers = NARROWEST)
    fun loadingNarrowestDark() = capture(darkTheme = true, state = LOADING)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun loadingNarrowestLightLargestText() = capture(darkTheme = false, state = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun loadingNarrowestDarkLargestText() = capture(darkTheme = true, state = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun loadingTabletLight() = capture(darkTheme = false, state = LOADING)

    @Test
    @Config(qualifiers = TABLET)
    fun loadingTabletDark() = capture(darkTheme = true, state = LOADING)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun loadingTabletLightLargestText() = capture(darkTheme = false, state = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun loadingTabletDarkLargestText() = capture(darkTheme = true, state = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = NARROWEST)
    fun unsavedNarrowestLight() = capture(darkTheme = false, state = UNSAVED)

    @Test
    @Config(qualifiers = NARROWEST)
    fun unsavedNarrowestDark() = capture(darkTheme = true, state = UNSAVED)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun unsavedNarrowestLightLargestText() = capture(darkTheme = false, state = UNSAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun unsavedNarrowestDarkLargestText() = capture(darkTheme = true, state = UNSAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun unsavedTabletLight() = capture(darkTheme = false, state = UNSAVED)

    @Test
    @Config(qualifiers = TABLET)
    fun unsavedTabletDark() = capture(darkTheme = true, state = UNSAVED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun unsavedTabletLightLargestText() = capture(darkTheme = false, state = UNSAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun unsavedTabletDarkLargestText() = capture(darkTheme = true, state = UNSAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = NARROWEST)
    fun unavailableNarrowestLight() = capture(darkTheme = false, state = UNAVAILABLE)

    @Test
    @Config(qualifiers = NARROWEST)
    fun unavailableNarrowestDark() = capture(darkTheme = true, state = UNAVAILABLE)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun unavailableNarrowestLightLargestText() = capture(darkTheme = false, state = UNAVAILABLE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun unavailableNarrowestDarkLargestText() = capture(darkTheme = true, state = UNAVAILABLE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun unavailableTabletLight() = capture(darkTheme = false, state = UNAVAILABLE)

    @Test
    @Config(qualifiers = TABLET)
    fun unavailableTabletDark() = capture(darkTheme = true, state = UNAVAILABLE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun unavailableTabletLightLargestText() = capture(darkTheme = false, state = UNAVAILABLE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun unavailableTabletDarkLargestText() = capture(darkTheme = true, state = UNAVAILABLE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = NARROWEST)
    fun offlineNarrowestLight() = capture(darkTheme = false, state = OFFLINE)

    @Test
    @Config(qualifiers = NARROWEST)
    fun offlineNarrowestDark() = capture(darkTheme = true, state = OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun offlineNarrowestLightLargestText() = capture(darkTheme = false, state = OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun offlineNarrowestDarkLargestText() = capture(darkTheme = true, state = OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun offlineTabletLight() = capture(darkTheme = false, state = OFFLINE)

    @Test
    @Config(qualifiers = TABLET)
    fun offlineTabletDark() = capture(darkTheme = true, state = OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun offlineTabletLightLargestText() = capture(darkTheme = false, state = OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun offlineTabletDarkLargestText() = capture(darkTheme = true, state = OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = NARROWEST)
    fun changesNarrowestLight() = capture(darkTheme = false, state = CHANGES)

    @Test
    @Config(qualifiers = NARROWEST)
    fun changesNarrowestDark() = capture(darkTheme = true, state = CHANGES)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun changesNarrowestLightLargestText() = capture(darkTheme = false, state = CHANGES, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun changesNarrowestDarkLargestText() = capture(darkTheme = true, state = CHANGES, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun changesTabletLight() = capture(darkTheme = false, state = CHANGES)

    @Test
    @Config(qualifiers = TABLET)
    fun changesTabletDark() = capture(darkTheme = true, state = CHANGES)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun changesTabletLightLargestText() = capture(darkTheme = false, state = CHANGES, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun changesTabletDarkLargestText() = capture(darkTheme = true, state = CHANGES, fontScale = LARGEST)

    @Test
    @Config(qualifiers = NARROWEST)
    fun planNarrowestLight() = capture(darkTheme = false, state = PLAN)

    @Test
    @Config(qualifiers = NARROWEST)
    fun planNarrowestDark() = capture(darkTheme = true, state = PLAN)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun planNarrowestLightLargestText() = capture(darkTheme = false, state = PLAN, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun planNarrowestDarkLargestText() = capture(darkTheme = true, state = PLAN, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun planTabletLight() = capture(darkTheme = false, state = PLAN)

    @Test
    @Config(qualifiers = TABLET)
    fun planTabletDark() = capture(darkTheme = true, state = PLAN)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun planTabletLightLargestText() = capture(darkTheme = false, state = PLAN, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun planTabletDarkLargestText() = capture(darkTheme = true, state = PLAN, fontScale = LARGEST)

    @Test
    @Config(qualifiers = NARROWEST)
    fun problemNarrowestLight() = capture(darkTheme = false, state = PROBLEM)

    @Test
    @Config(qualifiers = NARROWEST)
    fun problemNarrowestDark() = capture(darkTheme = true, state = PROBLEM)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun problemNarrowestLightLargestText() = capture(darkTheme = false, state = PROBLEM, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun problemNarrowestDarkLargestText() = capture(darkTheme = true, state = PROBLEM, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun problemTabletLight() = capture(darkTheme = false, state = PROBLEM)

    @Test
    @Config(qualifiers = TABLET)
    fun problemTabletDark() = capture(darkTheme = true, state = PROBLEM)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun problemTabletLightLargestText() = capture(darkTheme = false, state = PROBLEM, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun problemTabletDarkLargestText() = capture(darkTheme = true, state = PROBLEM, fontScale = LARGEST)

    @Test
    @Config(qualifiers = NARROWEST)
    fun conflictNarrowestLight() = capture(darkTheme = false, state = CONFLICT)

    @Test
    @Config(qualifiers = NARROWEST)
    fun conflictNarrowestDark() = capture(darkTheme = true, state = CONFLICT)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun conflictNarrowestLightLargestText() = capture(darkTheme = false, state = CONFLICT, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun conflictNarrowestDarkLargestText() = capture(darkTheme = true, state = CONFLICT, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun conflictTabletLight() = capture(darkTheme = false, state = CONFLICT)

    @Test
    @Config(qualifiers = TABLET)
    fun conflictTabletDark() = capture(darkTheme = true, state = CONFLICT)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun conflictTabletLightLargestText() = capture(darkTheme = false, state = CONFLICT, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun conflictTabletDarkLargestText() = capture(darkTheme = true, state = CONFLICT, fontScale = LARGEST)

    @Test
    @Config(qualifiers = NARROWEST)
    fun approvingNarrowestLight() = capture(darkTheme = false, state = APPROVING)

    @Test
    @Config(qualifiers = NARROWEST)
    fun approvingNarrowestDark() = capture(darkTheme = true, state = APPROVING)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun approvingNarrowestLightLargestText() = capture(darkTheme = false, state = APPROVING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_NARROWEST)
    fun approvingNarrowestDarkLargestText() = capture(darkTheme = true, state = APPROVING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun approvingTabletLight() = capture(darkTheme = false, state = APPROVING)

    @Test
    @Config(qualifiers = TABLET)
    fun approvingTabletDark() = capture(darkTheme = true, state = APPROVING)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun approvingTabletLightLargestText() = capture(darkTheme = false, state = APPROVING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun approvingTabletDarkLargestText() = capture(darkTheme = true, state = APPROVING, fontScale = LARGEST)

    private fun capture(darkTheme: Boolean, state: ReviewWorkspaceUiState, fontScale: Float = 1f) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) {
                Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface)) {
                    ReviewWorkspaceScreen(state, queueBeside(state), Workspaces.noActions, timeZone = UTC)
                }
            }
        }
        compose.onRoot().captureRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    /** The queue the workspace shows for the state, online and offline together with its review. */
    private fun queueBeside(state: ReviewWorkspaceUiState): ReviewQueueUiState {
        if (state.picked == null) return NO_REVIEWS
        return Workspaces.queue.copy(online = state.review.online)
    }

    private companion object {
        // The window less the 88 dp rail, tall enough for the whole spec and file.
        const val TABLET = "w1192dp-h1700dp-xhdpi"
        const val GERMAN_TABLET = "de-w1192dp-h4200dp-xhdpi"
        const val NARROWEST = "w512dp-h2700dp-xhdpi"
        const val GERMAN_NARROWEST = "de-w512dp-h7600dp-xhdpi"
        const val LARGEST = 2f

        val UTC: TimeZone = TimeZone.getTimeZone("UTC")
        val PICKED = Workspaces.picked
        val DECIDED = Workspaces.decided
        val ELSEWHERE = Workspaces.elsewhere
        val EMPTY = Workspaces.empty
        val LOADING = ReviewWorkspaceUiState(picked = Reviews.TASK_ID)
        val UNSAVED = LOADING.copy(review = ReviewUiState(taskId = Reviews.TASK_ID, online = false, now = NOW))
        val UNAVAILABLE = LOADING.copy(review = ReviewUiState(taskId = Reviews.TASK_ID, unavailable = true, now = NOW))
        val CHANGES = PICKED.copy(
            review = PICKED.review.copy(changesRequested = ChangesRequestedNotice("W2701", "Claude"))
        )
        val PLAN = PICKED.copy(review = PICKED.review.copy(planRequired = true))
        val APPROVING = PICKED.copy(review = PICKED.review.copy(approving = true))
        val PROBLEM = PICKED.copy(review = PICKED.review.copy(problem = ApproveProblem.EXPIRED))
        val CONFLICT = PICKED.copy(review = PICKED.review.copy(notice = ReviewNotice(ReviewConflict.Resubmitted)))

        // The saved review and file, both under a banner with the time they were saved.
        val EARLIER: Instant = NOW.minus(Duration.ofHours(2))
        val OFFLINE = PICKED.copy(
            review = PICKED.review.copy(online = false, fetchedAt = EARLIER),
            diff = PICKED.diff.copy(
                online = false,
                pages = mapOf(Diffs.heex.index to DiffPage(DiffContent(Diffs.heex), EARLIER))
            )
        )
        val NO_REVIEWS = ReviewQueueUiState(fetchedAt = NOW, hasAnswer = true)
    }
}
