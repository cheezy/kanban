package com.stridelikeaboss.app.push

import android.content.Context
import android.content.Intent
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isSelectable
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import com.stridelikeaboss.app.MainActivity
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.core.designsystem.R as DesignR
import org.junit.After
import org.junit.Rule
import org.junit.Test

/**
 * Answers Turn on notifications on a device, with the Accessibility Test
 * Framework's checks on, which give a real verdict only here. The stub answers
 * for Android, so no system dialog shows and no token is asked for.
 */
@OptIn(ExperimentalTestApi::class)
internal class NotifyPromptTest {
    @get:Rule
    val compose = createEmptyComposeRule()

    private val context = ApplicationProvider.getApplicationContext<Context>()
    private var scenario: ActivityScenario<MainActivity>? = null

    @After
    fun closeTheApp() {
        scenario?.close()
    }

    @Test
    fun turningNotificationsOnOpensTheShell() {
        compose.enableAccessibilityChecks()
        signIn("grant")

        val every = hasText(string(DesignR.string.notify_every)) and isSelectable()
        compose.waitUntilExactlyOneExists(every, WAIT_MILLIS)
        compose.onNode(every).performClick()
        compose.onNode(every).assertIsSelected()
        compose.onNodeWithText(string(DesignR.string.notify_turn_on)).performClick()

        compose.waitUntilExactlyOneExists(hasText(string(DesignR.string.tab_now)) and hasClickAction(), WAIT_MILLIS)
    }

    @Test
    fun aRefusedSaveKeepsThePromptWithItsNotice() {
        compose.enableAccessibilityChecks()
        signIn("fail")

        val turnOn = hasText(string(DesignR.string.notify_turn_on)) and hasClickAction()
        compose.waitUntilExactlyOneExists(turnOn, WAIT_MILLIS)
        compose.onNode(turnOn).performClick()

        compose.waitUntilExactlyOneExists(hasText(string(DesignR.string.notify_save_failed)), WAIT_MILLIS)
        compose.onNode(turnOn).assertIsDisplayed().performClick()
    }

    private fun string(id: Int): String = context.getString(id)

    private fun signIn(answer: String) {
        val launch = Intent(context, MainActivity::class.java)
            .putExtra(SignInViewModel.STUB_EXTRA, "allow")
            .putExtra(NotifyModule.STUB_EXTRA, answer)
        scenario = ActivityScenario.launch(launch)
        compose.waitUntilExactlyOneExists(hasText(string(DesignR.string.sign_in_action)), WAIT_MILLIS)
        compose.onNodeWithText(string(DesignR.string.sign_in_action)).performClick()
    }

    private companion object {
        const val WAIT_MILLIS = 10_000L
    }
}
