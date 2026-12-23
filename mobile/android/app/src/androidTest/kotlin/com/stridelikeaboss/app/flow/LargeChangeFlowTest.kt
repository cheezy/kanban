package com.stridelikeaboss.app.flow

import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.performClick
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.R as DesignR
import org.junit.After
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Opens a large change, which the server lets a tablet approve and a phone only send back. */
@RunWith(AndroidJUnit4::class)
internal class LargeChangeFlowTest {
    @get:Rule
    val compose = createEmptyComposeRule()

    private val app = FlowApp(compose)
    private val tooLarge = hasText(app.string(DesignR.string.review_queue_too_large_phone), substring = true)
    private val approveHere = hasText(app.string(DesignR.string.review_queue_approve_here), substring = true)
    private val hint = hasText(app.string(DesignR.string.review_large_hint), substring = true)
    private val approveElsewhere = app.button(DesignR.string.review_approve_elsewhere)
    private val size = hasText(
        app.string(
            DesignR.string.review_large_size,
            app.quantity(DesignR.plurals.review_queue_files, FILES),
            app.quantity(DesignR.plurals.review_large_lines, LINES)
        ),
        substring = true
    )

    @After
    fun closeTheApp() = app.close()

    @Test
    fun aLargeChangeIsGuardedOnAPhoneAndApprovedOnATablet() {
        app.signIn("large")
        val isTablet = app.hasRail
        app.tap(app.button(DesignR.string.tab_review))
        app.shows(app.firstRow and if (isTablet) approveHere else tooLarge)

        app.openFirstReview()

        if (isTablet) approves() else staysGuarded()
    }

    private fun approves() {
        app.hides(hint)
        app.hides(approveElsewhere)

        app.decision(app.approve).assertIsEnabled().performClick()

        app.shows(app.next)
    }

    /** Never presses the way to the web, which would leave the app for a browser. */
    private fun staysGuarded() {
        app.shows(size)
        app.shows(hint)
        app.decision(approveElsewhere).assertIsEnabled()
        app.hides(app.approve)
        app.decision(app.requestChanges).assertIsEnabled()
    }

    private companion object {
        const val FILES = 14
        const val LINES = 644
    }
}
