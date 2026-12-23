package com.stridelikeaboss.app.signin

import androidx.compose.runtime.Composable
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.app.update.UpdateRequiredScreen
import com.stridelikeaboss.core.auth.ApprovalUnlock
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.testing.BoldText
import com.stridelikeaboss.core.designsystem.testing.brokenWords
import com.stridelikeaboss.core.designsystem.testing.cutTexts
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * The screens before a sign-in with the largest text, the largest display
 * size and Bold text: nothing is cut off or broken mid-word, and the way on
 * can still be pressed.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class SignInAccessibilitySettingsTest {
    @get:Rule
    val compose = createComposeRule()

    private val pressed = mutableListOf<String>()

    @Test
    @Config(qualifiers = "de-$PHONE")
    fun `Sign in in German at the largest text is whole`() {
        show { SignIn(SignInPhase.SignedOut()) }

        assertWhole()
    }

    @Test
    @Config(qualifiers = "ja-$PHONE")
    fun `Sign in in Japanese at the largest text is whole`() {
        show { SignIn(SignInPhase.SignedOut()) }

        assertWhole()
    }

    @Test
    @Config(qualifiers = "de-$LARGEST_DISPLAY")
    fun `Sign in in German at the largest text and display size is whole`() {
        show { SignIn(SignInPhase.SignedOut()) }

        assertWhole()
    }

    @Test
    @Config(qualifiers = "de-$PHONE")
    fun `Sign in in German with bold text at the largest text is whole`() {
        show { BoldText { SignIn(SignInPhase.SignedOut()) } }

        assertWhole()
    }

    @Test
    @Config(qualifiers = "de-$LARGEST_DISPLAY")
    fun `the locked panel in German at the largest text and display size is whole`() {
        show { SignIn(SignInPhase.Locked) }

        assertWhole()
    }

    @Test
    @Config(qualifiers = "de-w320dp-h480dp-xxhdpi")
    fun `on the smallest window at the largest text the sign-in button scrolls into view and works`() {
        show { SignIn(SignInPhase.SignedOut()) }

        compose.onNode(hasClickAction() and hasText("Anmelden", substring = true))
            .performScrollTo()
            .assertIsDisplayed()
            .performClick()

        assertEquals(listOf("sign in"), pressed)
    }

    @Test
    @Config(qualifiers = "de-$LARGEST_DISPLAY")
    fun `Update required in German at the largest text and display size is whole`() {
        show { UpdateRequiredScreen(onOpenStore = {}) }

        assertWhole()
    }

    @Test
    @Config(qualifiers = "ja-$LARGEST_DISPLAY")
    fun `Update required in Japanese at the largest text and display size is whole`() {
        show { UpdateRequiredScreen(onOpenStore = {}) }

        assertWhole()
    }

    @Composable
    private fun SignIn(phase: SignInPhase) {
        val actions = object : SignInActions {
            override fun onSignIn() {
                pressed += "sign in"
            }

            override fun onCreateAccount() = Unit

            override fun onSeePlans() = Unit
        }
        SignInScreen(SignInUiState(phase, ApprovalUnlock.BIOMETRIC), actions)
    }

    private fun show(content: @Composable () -> Unit) {
        RuntimeEnvironment.setFontScale(2f)
        compose.setContent { StrideTheme(darkTheme = false) { content() } }
        compose.waitForIdle()
    }

    private fun assertWhole() {
        assertEquals(emptyList<String>(), compose.cutTexts())
        assertEquals(emptyList<String>(), compose.brokenWords())
    }

    private companion object {
        /** Tall enough that a whole screen fits. */
        const val PHONE = "w411dp-h2400dp-xxhdpi"

        /** The Pixel 7's width at its largest display size. */
        const val LARGEST_DISPLAY = "w320dp-h3200dp-xxhdpi"
    }
}
