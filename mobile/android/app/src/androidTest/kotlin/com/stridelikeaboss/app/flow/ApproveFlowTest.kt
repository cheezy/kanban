package com.stridelikeaboss.app.flow

import android.icu.text.ListFormatter
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isSelected
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.performClick
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.R as DesignR
import org.junit.After
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Approves a review with a finger that matches and one that does not. The
 * debug build's stub signs in place of the prompt and the Keystore; the real
 * prompt is `ApprovalKeyTest`'s.
 */
@RunWith(AndroidJUnit4::class)
internal class ApproveFlowTest {
    @get:Rule
    val compose = createEmptyComposeRule()

    private val app = FlowApp(compose)
    private val approved = hasText(
        app.string(DesignR.string.review_approved_can_start, ListFormatter.getInstance().format("W102", "W103"))
    )

    @After
    fun closeTheApp() = app.close()

    @Test
    fun aMatchApprovesTheReviewAndNextOpensTheNextOne() {
        app.signIn("allow")
        app.openFirstReview()

        app.decision(app.approve).assertIsEnabled().performClick()

        app.shows(approved)
        app.hides(app.approve)

        app.tap(app.next)

        app.hides(approved)
        app.decision(app.approve).assertIsEnabled()
        if (app.hasRail) app.shows(hasText(NEXT_REVIEW, substring = true) and hasClickAction() and isSelected())
    }

    @Test
    fun aFingerThatDoesNotMatchLeavesTheReviewOpen() {
        app.signIn("nomatch")
        app.openFirstReview()

        app.decision(app.approve).assertIsEnabled().performClick()
        compose.waitForIdle()

        app.hides(app.next)
        app.hides(hasTestTag(PROBLEM_TAG))
        app.shows(app.title)

        // The stub signs only a second press, so its toast proves the first one reached the prompt.
        app.decision(app.approve).assertIsEnabled().performClick()
        app.shows(approved)
    }

    private companion object {
        /** The queue's next review this device may approve, and `:feature:review`'s tag of a failed approval's notice. */
        const val NEXT_REVIEW = "W118"
        const val PROBLEM_TAG = "review-problem"
    }
}
