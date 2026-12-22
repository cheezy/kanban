package com.stridelikeaboss.app

import android.content.Context
import android.content.Intent
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.core.designsystem.R as DesignR
import org.junit.After
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/**
 * Signs in through the stub and opens one destination on a device, with the
 * Accessibility Test Framework's checks on, which give a real verdict only
 * here: the destination is selected with its label, its title is a heading,
 * and Now reads the fixtures' count in words. One run per destination; Now is
 * reached from Review, so its tap is what selects it. Internal because
 * `MainActivity` is; names stay without spaces, which D8 rejects below API 30.
 */
@OptIn(ExperimentalTestApi::class)
@RunWith(Parameterized::class)
internal class ShellTest(private val destination: Destination) {
    @get:Rule
    val compose = createEmptyComposeRule()

    private val context = ApplicationProvider.getApplicationContext<Context>()
    private var scenario: ActivityScenario<MainActivity>? = null

    @After
    fun closeTheApp() {
        scenario?.close()
    }

    private fun string(id: Int): String = context.getString(id)

    @Test
    fun destinationOpensWithTalkBackLabels() {
        compose.enableAccessibilityChecks()
        val launch = Intent(context, MainActivity::class.java).putExtra(SignInViewModel.STUB_EXTRA, "allow")
        scenario = ActivityScenario.launch(launch)
        compose.waitUntilExactlyOneExists(hasText(string(DesignR.string.sign_in_action)), WAIT_MILLIS)
        compose.onNodeWithText(string(DesignR.string.sign_in_action)).performClick()
        val waiting = context.resources.getQuantityString(DesignR.plurals.goal_waiting_on_you, COUNT, COUNT)
        compose.waitUntilExactlyOneExists(
            hasText(string(Destination.NOW.label)) and hasStateDescription(waiting),
            WAIT_MILLIS
        )
        // The avatar on the bar's screens, the rail's last row beside it.
        val settings = string(DesignR.string.shell_settings)
        compose.onNode((hasContentDescription(settings) or hasText(settings)) and hasClickAction()).assertIsDisplayed()
        if (destination == Destination.NOW) tap(string(Destination.REVIEW.label))

        val name = string(destination.label)
        tap(name)

        compose.onNode(navigationItem(name)).assertIsSelected()
        compose.onNode(isHeading() and hasText(name)).assertIsDisplayed()
    }

    private fun tap(name: String) {
        compose.onNode(navigationItem(name)).performClick()
    }

    /** The bar's item named [name]; the Agents board's own switch has an Agents chip too. */
    private fun navigationItem(name: String): SemanticsMatcher =
        hasText(name) and hasClickAction() and !hasAnyAncestor(hasTestTag(AGENTS_SWITCH))

    private fun hasStateDescription(reading: String): SemanticsMatcher =
        SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, reading)

    companion object {
        private const val WAIT_MILLIS = 10_000L

        // feature:agents' AgentsTags.SWITCH, internal to its module.
        private const val AGENTS_SWITCH = "agents-switch"

        /** The decisions waiting in the stub's fixtures. */
        private const val COUNT = 4

        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun destinations(): List<Destination> = Destination.entries
    }
}
