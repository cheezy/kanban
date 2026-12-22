package com.stridelikeaboss.app

import android.content.Context
import androidx.compose.material3.Text
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertHasClickAction
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.app.signin.SignInActions
import com.stridelikeaboss.app.signin.SignInPhase
import com.stridelikeaboss.app.signin.SignInUiState
import com.stridelikeaboss.core.auth.ApprovalUnlock
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.feature.settings.notify.NotifyGate
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** A shell whose controls do nothing, for tests that only read the root. */
internal object NoShellActions : ShellActions {
    override fun select(destination: Destination) = Unit

    override fun back(): Boolean = false

    override fun openSettings() = Unit

    override fun openNewTask() = Unit

    override fun closeSheet() = Unit

    override fun closeReview() = Unit
}

// Robolectric's legacy graphics cannot draw the screens' vector icons, and its
// default window is too short to hold Sign in, so the tests run on the phone's.
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h914dp-xxhdpi")
class StrideAppTest {
    @get:Rule
    val compose = createComposeRule()

    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val pressed = mutableListOf<String>()
    private val opened = mutableListOf<String>()
    private val actions = object : SignInActions {
        override fun onSignIn() {
            pressed += "sign in"
        }

        override fun onCreateAccount() = Unit

        override fun onSeePlans() = Unit
    }

    @Before
    fun checkAccessibility() {
        compose.enableAccessibilityChecks()
    }

    private fun show(
        state: AppUiState,
        phase: SignInPhase,
        shell: ShellState = ShellState(),
        gate: NotifyGate = NotifyGate.ANSWERED
    ) {
        compose.setContent {
            StrideTheme {
                StrideApp(
                    screen = RootScreen.of(state, phase, gate),
                    notify = { Text(PROMPT) },
                    signIn = SignInUiState(phase, ApprovalUnlock.DEVICE_CREDENTIAL),
                    signInActions = actions,
                    shell = shell,
                    shellActions = NoShellActions,
                    onOpenStore = { opened += it }
                )
            }
        }
    }

    private fun string(id: Int): String = context.getString(id)

    @Test
    fun `a signed-in device shows the shell`() {
        show(AppUiState.UpToDate, SIGNED_IN)

        compose.onNodeWithText(string(DesignR.string.tab_agents)).assertIsDisplayed()
        compose.onNodeWithText(string(DesignR.string.sign_in_action)).assertDoesNotExist()
        compose.onNodeWithText(string(DesignR.string.update_required_title)).assertDoesNotExist()
    }

    @Test
    fun `the notifications prompt shows in the shell's place until it is answered`() {
        show(AppUiState.UpToDate, SIGNED_IN, ShellState(waiting = 4, person = PERSON), NotifyGate.ASK)

        compose.onNodeWithText(PROMPT).assertIsDisplayed()
        compose.onNodeWithText(string(DesignR.string.tab_now)).assertDoesNotExist()
        compose.onNodeWithContentDescription(PERSON, substring = true).assertDoesNotExist()
    }

    @Test
    fun `an answered prompt shows nothing of itself`() {
        show(AppUiState.UpToDate, SIGNED_IN)

        compose.onNodeWithText(PROMPT).assertDoesNotExist()
    }

    @Test
    fun `nothing shows before the token store answers`() {
        show(AppUiState.UpToDate, SignInPhase.Starting)

        compose.onAllNodes(hasText("", substring = true)).assertCountEquals(0)
    }

    @Test
    fun `nothing shows while the server checks the plan`() {
        show(AppUiState.UpToDate, SignInPhase.SignedIn(SignInPhase.Access.CHECKING))

        compose.onAllNodes(hasText("", substring = true)).assertCountEquals(0)
    }

    @Test
    fun `a signed-out device shows nothing the server said about the last person`() {
        show(AppUiState.UpToDate, SignInPhase.SignedOut(), ShellState(waiting = 4, person = PERSON))

        compose.onNodeWithText(string(DesignR.string.sign_in_action)).assertIsDisplayed()
        compose.onNodeWithText(PERSON, substring = true).assertDoesNotExist()
        compose.onNodeWithContentDescription(PERSON, substring = true).assertDoesNotExist()
        compose.onNodeWithText("4").assertDoesNotExist()
        compose.onNodeWithText(string(DesignR.string.tab_now)).assertDoesNotExist()
    }

    @Test
    fun `a signed-out device shows Sign in, whose button starts a sign-in`() {
        show(AppUiState.UpToDate, SignInPhase.SignedOut())

        compose.onNodeWithText(string(DesignR.string.sign_in_tagline)).assertIsDisplayed()
        compose.onNodeWithText(string(DesignR.string.sign_in_action)).assertHasClickAction().performClick()

        assertEquals(listOf("sign in"), pressed)
    }

    @Test
    fun `a locked person sees the panel in the app's place`() {
        show(AppUiState.UpToDate, SignInPhase.Locked)

        compose.onNodeWithText(string(DesignR.string.sign_in_locked_title)).assertIsDisplayed()
    }

    @Test
    fun `a required update replaces the app and its button opens the store link`() {
        show(AppUiState.UpdateRequired(LINK), SIGNED_IN)

        compose.onNodeWithText(string(DesignR.string.tab_now)).assertDoesNotExist()
        compose.onNode(isHeading()).assertTextEquals(string(DesignR.string.update_required_title))
        compose.onNodeWithText(string(DesignR.string.update_required_message)).assertIsDisplayed()
        // The App Store button is iOS's, and Android's resources leave its string out.
        compose.onNodeWithText(APP_STORE, substring = true).assertDoesNotExist()
        compose.onNodeWithText(string(DesignR.string.update_required_action_play))
            .assertHasClickAction()
            .performClick()

        assertEquals(listOf(LINK), opened)
    }

    @Test
    fun `a required update replaces Sign in too`() {
        show(AppUiState.UpdateRequired(LINK), SignInPhase.SignedOut())

        compose.onNode(isHeading()).assertTextEquals(string(DesignR.string.update_required_title))
        compose.onNodeWithText(string(DesignR.string.sign_in_action)).assertDoesNotExist()
    }

    private companion object {
        const val LINK = "https://play.google.com/store/apps/details?id=com.stridelikeaboss.app"
        const val APP_STORE = "App Store"
        const val PERSON = "Alex Example"
        const val PROMPT = "The notifications prompt"
        val SIGNED_IN = SignInPhase.SignedIn(SignInPhase.Access.UNLOCKED)
    }
}
