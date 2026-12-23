package com.stridelikeaboss.app

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.stridelikeaboss.app.signin.SignInActions
import com.stridelikeaboss.app.signin.SignInPhase
import com.stridelikeaboss.app.signin.SignInScreen
import com.stridelikeaboss.app.signin.SignInUiState
import com.stridelikeaboss.app.update.UpdateRequiredScreen
import com.stridelikeaboss.core.auth.ApprovalUnlock
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.testing.StrideRoborazzi
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * The shell, Sign in, the locked panel and Update required on a foldable's
 * two displays: the bottom bar on the outer one and the rail on the inner one.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class FoldableScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun shellOuterLight() = capture(darkTheme = false, state = SHELL)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun shellOuterDark() = capture(darkTheme = true, state = SHELL)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun shellInnerLight() = capture(darkTheme = false, state = SHELL)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun shellInnerDark() = capture(darkTheme = true, state = SHELL)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun shellOuterLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = SHELL)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun shellOuterDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = SHELL)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET)
    fun shellInnerLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = SHELL)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET)
    fun shellInnerDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = SHELL)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun signInOuterLight() = capture(darkTheme = false, state = SIGN_IN)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun signInOuterDark() = capture(darkTheme = true, state = SIGN_IN)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun signInInnerLight() = capture(darkTheme = false, state = SIGN_IN)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun signInInnerDark() = capture(darkTheme = true, state = SIGN_IN)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun signInOuterLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = SIGN_IN)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun signInOuterDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = SIGN_IN)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET)
    fun signInInnerLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = SIGN_IN)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET)
    fun signInInnerDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = SIGN_IN)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun lockedOuterLight() = capture(darkTheme = false, state = LOCKED)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun lockedOuterDark() = capture(darkTheme = true, state = LOCKED)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun lockedInnerLight() = capture(darkTheme = false, state = LOCKED)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun lockedInnerDark() = capture(darkTheme = true, state = LOCKED)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun lockedOuterLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = LOCKED)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun lockedOuterDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = LOCKED)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET)
    fun lockedInnerLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = LOCKED)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET)
    fun lockedInnerDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = LOCKED)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun updateOuterLight() = capture(darkTheme = false, state = UPDATE)

    @Test
    @Config(qualifiers = OUTER_PHONE)
    fun updateOuterDark() = capture(darkTheme = true, state = UPDATE)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun updateInnerLight() = capture(darkTheme = false, state = UPDATE)

    @Test
    @Config(qualifiers = INNER_TABLET)
    fun updateInnerDark() = capture(darkTheme = true, state = UPDATE)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun updateOuterLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = UPDATE)

    @Test
    @Config(qualifiers = GERMAN_OUTER_PHONE)
    fun updateOuterDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = UPDATE)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET)
    fun updateInnerLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, state = UPDATE)

    @Test
    @Config(qualifiers = GERMAN_INNER_TABLET)
    fun updateInnerDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, state = UPDATE)

    @OptIn(ExperimentalRoborazziApi::class)
    private fun capture(darkTheme: Boolean, fontScale: Float = 1f, state: @Composable () -> Unit) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) {
                Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface)) { state() }
            }
        }
        compose.waitForIdle()
        captureScreenRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    private companion object {
        // The Pixel Fold's displays; at 200% tall enough for the whole screen.
        const val OUTER_PHONE = "w411dp-h797dp-420dpi"
        const val INNER_TABLET = "w841dp-h701dp-420dpi"
        const val GERMAN_OUTER_PHONE = "de-w411dp-h2000dp-420dpi"
        const val GERMAN_INNER_TABLET = "de-w841dp-h1300dp-420dpi"
        const val LARGEST = 2f

        val SHELL: @Composable () -> Unit = {
            AppShell(ShellState(waiting = 4, person = "Alex Example"), NoShellActions)
        }
        val SIGN_IN: @Composable () -> Unit = { SignIn(SignInPhase.SignedOut()) }
        val LOCKED: @Composable () -> Unit = { SignIn(SignInPhase.Locked) }
        val UPDATE: @Composable () -> Unit = { UpdateRequiredScreen(onOpenStore = {}) }

        @Composable
        fun SignIn(phase: SignInPhase) = SignInScreen(SignInUiState(phase, ApprovalUnlock.BIOMETRIC), NoActions)

        object NoActions : SignInActions {
            override fun onSignIn() = Unit

            override fun onCreateAccount() = Unit

            override fun onSeePlans() = Unit
        }
    }
}
