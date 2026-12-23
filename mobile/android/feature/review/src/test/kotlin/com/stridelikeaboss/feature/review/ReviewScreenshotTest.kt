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
import com.stridelikeaboss.core.data.ReviewOutcome
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.testing.StrideRoborazzi
import java.time.Duration
import java.util.TimeZone
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * The review as the AndroidReview, AndroidDecided, AndroidResubmitted,
 * AndroidApprove, AndroidPlanRequired, AndroidLarge and AndroidLargestText
 * boards draw it, with its offline, unavailable, loading, nothing-saved,
 * approving and approval-problem states.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ReviewScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = PHONE)
    fun reviewPhoneLight() = capture(darkTheme = false, state = REVIEW)

    @Test
    @Config(qualifiers = PHONE)
    fun reviewPhoneDark() = capture(darkTheme = true, state = REVIEW)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun reviewPhoneLightLargestText() = capture(darkTheme = false, state = REVIEW, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun reviewPhoneDarkLargestText() = capture(darkTheme = true, state = REVIEW, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun reviewTabletLight() = capture(darkTheme = false, state = REVIEW)

    @Test
    @Config(qualifiers = TABLET)
    fun reviewTabletDark() = capture(darkTheme = true, state = REVIEW)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun reviewTabletLightLargestText() = capture(darkTheme = false, state = REVIEW, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun reviewTabletDarkLargestText() = capture(darkTheme = true, state = REVIEW, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun decidedPhoneLight() = capture(darkTheme = false, state = DECIDED)

    @Test
    @Config(qualifiers = PHONE)
    fun decidedPhoneDark() = capture(darkTheme = true, state = DECIDED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun decidedPhoneLightLargestText() = capture(darkTheme = false, state = DECIDED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun decidedPhoneDarkLargestText() = capture(darkTheme = true, state = DECIDED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun decidedTabletLight() = capture(darkTheme = false, state = DECIDED)

    @Test
    @Config(qualifiers = TABLET)
    fun decidedTabletDark() = capture(darkTheme = true, state = DECIDED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun decidedTabletLightLargestText() = capture(darkTheme = false, state = DECIDED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun decidedTabletDarkLargestText() = capture(darkTheme = true, state = DECIDED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun resubmittedPhoneLight() = capture(darkTheme = false, state = RESUBMITTED)

    @Test
    @Config(qualifiers = PHONE)
    fun resubmittedPhoneDark() = capture(darkTheme = true, state = RESUBMITTED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun resubmittedPhoneLightLargestText() = capture(darkTheme = false, state = RESUBMITTED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun resubmittedPhoneDarkLargestText() = capture(darkTheme = true, state = RESUBMITTED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun resubmittedTabletLight() = capture(darkTheme = false, state = RESUBMITTED)

    @Test
    @Config(qualifiers = TABLET)
    fun resubmittedTabletDark() = capture(darkTheme = true, state = RESUBMITTED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun resubmittedTabletLightLargestText() = capture(darkTheme = false, state = RESUBMITTED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun resubmittedTabletDarkLargestText() = capture(darkTheme = true, state = RESUBMITTED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun offlinePhoneLight() = capture(darkTheme = false, state = OFFLINE)

    @Test
    @Config(qualifiers = PHONE)
    fun offlinePhoneDark() = capture(darkTheme = true, state = OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun offlinePhoneLightLargestText() = capture(darkTheme = false, state = OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun offlinePhoneDarkLargestText() = capture(darkTheme = true, state = OFFLINE, fontScale = LARGEST)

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
    @Config(qualifiers = PHONE)
    fun unavailablePhoneLight() = capture(darkTheme = false, state = UNAVAILABLE)

    @Test
    @Config(qualifiers = PHONE)
    fun unavailablePhoneDark() = capture(darkTheme = true, state = UNAVAILABLE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun unavailablePhoneLightLargestText() = capture(darkTheme = false, state = UNAVAILABLE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun unavailablePhoneDarkLargestText() = capture(darkTheme = true, state = UNAVAILABLE, fontScale = LARGEST)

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
    @Config(qualifiers = PHONE)
    fun loadingPhoneLight() = capture(darkTheme = false, state = LOADING)

    @Test
    @Config(qualifiers = PHONE)
    fun loadingPhoneDark() = capture(darkTheme = true, state = LOADING)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun loadingPhoneLightLargestText() = capture(darkTheme = false, state = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun loadingPhoneDarkLargestText() = capture(darkTheme = true, state = LOADING, fontScale = LARGEST)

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
    @Config(qualifiers = PHONE)
    fun nothingSavedPhoneLight() = capture(darkTheme = false, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = PHONE)
    fun nothingSavedPhoneDark() = capture(darkTheme = true, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun nothingSavedPhoneLightLargestText() = capture(darkTheme = false, state = NOTHING_SAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun nothingSavedPhoneDarkLargestText() = capture(darkTheme = true, state = NOTHING_SAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun nothingSavedTabletLight() = capture(darkTheme = false, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = TABLET)
    fun nothingSavedTabletDark() = capture(darkTheme = true, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun nothingSavedTabletLightLargestText() = capture(darkTheme = false, state = NOTHING_SAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun nothingSavedTabletDarkLargestText() = capture(darkTheme = true, state = NOTHING_SAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun approvedPhoneLight() = capture(darkTheme = false, state = APPROVED)

    @Test
    @Config(qualifiers = PHONE)
    fun approvedPhoneDark() = capture(darkTheme = true, state = APPROVED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun approvedPhoneLightLargestText() = capture(darkTheme = false, state = APPROVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun approvedPhoneDarkLargestText() = capture(darkTheme = true, state = APPROVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun approvedTabletLight() = capture(darkTheme = false, state = APPROVED)

    @Test
    @Config(qualifiers = TABLET)
    fun approvedTabletDark() = capture(darkTheme = true, state = APPROVED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun approvedTabletLightLargestText() = capture(darkTheme = false, state = APPROVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun approvedTabletDarkLargestText() = capture(darkTheme = true, state = APPROVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun changesRequestedPhoneLight() = capture(darkTheme = false, state = CHANGES)

    @Test
    @Config(qualifiers = PHONE)
    fun changesRequestedPhoneDark() = capture(darkTheme = true, state = CHANGES)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun changesRequestedPhoneLightLargestText() = capture(darkTheme = false, state = CHANGES, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun changesRequestedPhoneDarkLargestText() = capture(darkTheme = true, state = CHANGES, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun changesRequestedTabletLight() = capture(darkTheme = false, state = CHANGES)

    @Test
    @Config(qualifiers = TABLET)
    fun changesRequestedTabletDark() = capture(darkTheme = true, state = CHANGES)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun changesRequestedTabletLightLargestText() = capture(darkTheme = false, state = CHANGES, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun changesRequestedTabletDarkLargestText() = capture(darkTheme = true, state = CHANGES, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun planRequiredPhoneLight() = capture(darkTheme = false, state = PLAN_REQUIRED)

    @Test
    @Config(qualifiers = PHONE)
    fun planRequiredPhoneDark() = capture(darkTheme = true, state = PLAN_REQUIRED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun planRequiredPhoneLightLargestText() = capture(darkTheme = false, state = PLAN_REQUIRED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun planRequiredPhoneDarkLargestText() = capture(darkTheme = true, state = PLAN_REQUIRED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun planRequiredTabletLight() = capture(darkTheme = false, state = PLAN_REQUIRED)

    @Test
    @Config(qualifiers = TABLET)
    fun planRequiredTabletDark() = capture(darkTheme = true, state = PLAN_REQUIRED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun planRequiredTabletLightLargestText() = capture(darkTheme = false, state = PLAN_REQUIRED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun planRequiredTabletDarkLargestText() = capture(darkTheme = true, state = PLAN_REQUIRED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun largePhoneLight() = capture(darkTheme = false, state = LARGE)

    @Test
    @Config(qualifiers = PHONE)
    fun largePhoneDark() = capture(darkTheme = true, state = LARGE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun largePhoneLightLargestText() = capture(darkTheme = false, state = LARGE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun largePhoneDarkLargestText() = capture(darkTheme = true, state = LARGE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun largeTabletLight() = capture(darkTheme = false, state = LARGE)

    @Test
    @Config(qualifiers = TABLET)
    fun largeTabletDark() = capture(darkTheme = true, state = LARGE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun largeTabletLightLargestText() = capture(darkTheme = false, state = LARGE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun largeTabletDarkLargestText() = capture(darkTheme = true, state = LARGE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun problemPhoneLight() = capture(darkTheme = false, state = PROBLEM)

    @Test
    @Config(qualifiers = PHONE)
    fun problemPhoneDark() = capture(darkTheme = true, state = PROBLEM)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun problemPhoneLightLargestText() = capture(darkTheme = false, state = PROBLEM, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun problemPhoneDarkLargestText() = capture(darkTheme = true, state = PROBLEM, fontScale = LARGEST)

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
    @Config(qualifiers = PHONE)
    fun approvingPhoneLight() = capture(darkTheme = false, state = APPROVING)

    @Test
    @Config(qualifiers = PHONE)
    fun approvingPhoneDark() = capture(darkTheme = true, state = APPROVING)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun approvingPhoneLightLargestText() = capture(darkTheme = false, state = APPROVING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun approvingPhoneDarkLargestText() = capture(darkTheme = true, state = APPROVING, fontScale = LARGEST)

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

    private fun capture(darkTheme: Boolean, state: ReviewUiState, fontScale: Float = 1f) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) {
                Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface)) {
                    ReviewScreen(
                        state = state,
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
        compose.onRoot().captureRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    private companion object {
        // Tall enough for the whole review, so nothing past the window's edge is left out of the image.
        const val PHONE = "w411dp-h2000dp-xxhdpi"
        const val TABLET = "w1280dp-h1600dp-xhdpi"
        const val GERMAN_PHONE = "de-w411dp-h4400dp-xxhdpi"
        const val GERMAN_TABLET = "de-w1280dp-h3000dp-xhdpi"
        const val LARGEST = 2f

        val UTC: TimeZone = TimeZone.getTimeZone("UTC")

        // The decision buttons as the AndroidReview board draws them, enabled.
        val REVIEW = ReviewUiState(
            taskId = Reviews.TASK_ID,
            review = ReviewContent(Reviews.seatCount),
            fetchedAt = NOW,
            now = NOW
        )
        val DECIDED = REVIEW.copy(
            notice = ReviewNotice(
                ReviewConflict.AlreadyDecided("Sam Rivera", ReviewOutcome.APPROVED, NOW.minus(Duration.ofMinutes(2)))
            )
        )
        val RESUBMITTED = REVIEW.copy(notice = ReviewNotice(ReviewConflict.Resubmitted))
        val OFFLINE = REVIEW.copy(fetchedAt = NOW.minus(Duration.ofHours(2)), online = false)
        val UNAVAILABLE = ReviewUiState(taskId = Reviews.TASK_ID, unavailable = true, now = NOW)
        val LOADING = ReviewUiState(taskId = Reviews.TASK_ID, now = NOW)
        val NOTHING_SAVED = ReviewUiState(taskId = Reviews.TASK_ID, online = false, now = NOW)

        // The AndroidApprove board's toast after an approval, which hides the decision buttons.
        val APPROVED = REVIEW.copy(approved = ApprovedNotice(listOf("W2702", "W2703")))

        // The AndroidChanges board's toast once the changes went, which hides the decision buttons too.
        val CHANGES = REVIEW.copy(changesRequested = ChangesRequestedNotice("W2701", "Claude"))
        val PLAN_REQUIRED = REVIEW.copy(planRequired = true)
        val LARGE = REVIEW.copy(review = ReviewContent(Reviews.large))
        val PROBLEM = REVIEW.copy(problem = ApproveProblem.EXPIRED)

        // The approval on its way: the decision buttons wait for its answer.
        val APPROVING = REVIEW.copy(approving = true)
    }
}
