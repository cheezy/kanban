package com.stridelikeaboss.app.flow

import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsNotFocused
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.R as DesignR
import org.junit.After
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Sends a note back to the agent from the review, and sees the review leave the person's hands. */
@RunWith(AndroidJUnit4::class)
internal class RequestChangesFlowTest {
    @get:Rule
    val compose = createEmptyComposeRule()

    private val app = FlowApp(compose)

    @After
    fun closeTheApp() = app.close()

    @Test
    fun requestsChangesFromAReview() {
        val field = hasText(app.string(DesignR.string.review_changes_field)) and hasSetTextAction()
        val send = app.button(DesignR.string.now_reply_send)
        app.signIn("allow")
        app.openFirstReview()

        app.decision(app.requestChanges).assertIsEnabled().performClick()

        app.shows(field)
        compose.onNode(field).assertIsNotFocused()
        compose.onNode(send).assertIsNotEnabled()

        compose.onNode(field).performTextInput(NOTE)
        app.shows(send)
        compose.onNode(send).assertIsEnabled().performClick()

        app.shows(hasText(app.string(DesignR.string.review_changes_sent, "W101", "Claude")))
        app.hides(field)
        app.hides(app.approve)
        app.hides(app.requestChanges)
    }

    private companion object {
        const val NOTE = "Keep the old error text"
    }
}
