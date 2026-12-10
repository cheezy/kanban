package com.stridelikeaboss.app.signin

import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onRoot
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.captureRoboImage
import com.stridelikeaboss.core.auth.ApprovalUnlock
import com.stridelikeaboss.core.auth.SignInError
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.testing.StrideRoborazzi
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * Each state of Sign in (signed out, a failed attempt, an attempt under way,
 * the locked panel) in light and dark at 100% and 200% font scale, on the
 * phone and the tablet; the 200% images are in German, whose labels run
 * longest, in a window tall enough to hold the whole screen. The longest
 * message of a failed attempt is drawn at 200% on the phone as well.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class SignInScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = PHONE)
    fun phoneLight() = capture(darkTheme = false)

    @Test
    @Config(qualifiers = PHONE)
    fun phoneDark() = capture(darkTheme = true)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun phoneLightLargestText() = capture(darkTheme = false, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun phoneDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun tabletLight() = capture(darkTheme = false)

    @Test
    @Config(qualifiers = TABLET)
    fun tabletDark() = capture(darkTheme = true)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun tabletLightLargestText() = capture(darkTheme = false, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun tabletDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun problemLight() = capture(darkTheme = false, phase = NO_SCREEN_LOCK)

    @Test
    @Config(qualifiers = PHONE)
    fun problemDark() = capture(darkTheme = true, phase = NO_SCREEN_LOCK)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun problemLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, phase = NO_SCREEN_LOCK)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun problemDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, phase = NO_SCREEN_LOCK)

    @Test
    @Config(qualifiers = TABLET)
    fun problemTabletLight() = capture(darkTheme = false, phase = NO_SCREEN_LOCK)

    @Test
    @Config(qualifiers = TABLET)
    fun problemTabletDark() = capture(darkTheme = true, phase = NO_SCREEN_LOCK)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun problemTabletLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, phase = NO_SCREEN_LOCK)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun problemTabletDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, phase = NO_SCREEN_LOCK)

    @Test
    @Config(qualifiers = PHONE)
    fun signingInLight() = capture(darkTheme = false, phase = SignInPhase.SigningIn)

    @Test
    @Config(qualifiers = PHONE)
    fun signingInDark() = capture(darkTheme = true, phase = SignInPhase.SigningIn)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun signingInLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, phase = SignInPhase.SigningIn)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun signingInDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, phase = SignInPhase.SigningIn)

    @Test
    @Config(qualifiers = TABLET)
    fun signingInTabletLight() = capture(darkTheme = false, phase = SignInPhase.SigningIn)

    @Test
    @Config(qualifiers = TABLET)
    fun signingInTabletDark() = capture(darkTheme = true, phase = SignInPhase.SigningIn)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun signingInTabletLightLargestText() =
        capture(darkTheme = false, fontScale = LARGEST, phase = SignInPhase.SigningIn)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun signingInTabletDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, phase = SignInPhase.SigningIn)

    @Test
    @Config(qualifiers = PHONE)
    fun lockedLight() = capture(darkTheme = false, phase = SignInPhase.Locked)

    @Test
    @Config(qualifiers = PHONE)
    fun lockedDark() = capture(darkTheme = true, phase = SignInPhase.Locked)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun lockedLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, phase = SignInPhase.Locked)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun lockedDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, phase = SignInPhase.Locked)

    @Test
    @Config(qualifiers = TABLET)
    fun lockedTabletLight() = capture(darkTheme = false, phase = SignInPhase.Locked)

    @Test
    @Config(qualifiers = TABLET)
    fun lockedTabletDark() = capture(darkTheme = true, phase = SignInPhase.Locked)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun lockedTabletLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, phase = SignInPhase.Locked)

    @Test
    @Config(qualifiers = GERMAN_TALL_TABLET)
    fun lockedTabletDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, phase = SignInPhase.Locked)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun longestProblemLightLargestText() = capture(darkTheme = false, fontScale = LARGEST, phase = NO_BIOMETRIC)

    @Test
    @Config(qualifiers = GERMAN_TALL_PHONE)
    fun longestProblemDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST, phase = NO_BIOMETRIC)

    private fun capture(darkTheme: Boolean, fontScale: Float = 1f, phase: SignInPhase = SignInPhase.SignedOut()) {
        RuntimeEnvironment.setFontScale(fontScale)
        // The spinner turns for ever; the test moves the clock itself, so the image is the same every run.
        compose.mainClock.autoAdvance = false
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) {
                SignInScreen(SignInUiState(phase, ApprovalUnlock.BIOMETRIC), NoActions)
            }
        }
        compose.mainClock.advanceTimeByFrame()
        compose.mainClock.advanceTimeBy(SPINNER_MILLIS)
        compose.onRoot().captureRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    private object NoActions : SignInActions {
        override fun onSignIn() = Unit

        override fun onCreateAccount() = Unit

        override fun onSeePlans() = Unit
    }

    private companion object {
        const val PHONE = "w411dp-h914dp-xxhdpi"
        const val TABLET = "w1280dp-h800dp-xhdpi"

        // At 200% the screen is taller than either device and scrolls, so these
        // windows are as tall as the screen and the image holds every part of it.
        const val GERMAN_TALL_PHONE = "de-w411dp-h2000dp-xxhdpi"
        const val GERMAN_TALL_TABLET = "de-w1280dp-h1200dp-xhdpi"
        const val LARGEST = 2f

        /** Far enough into the spinner's turn for its arc to show. */
        const val SPINNER_MILLIS = 400L
        val NO_SCREEN_LOCK = SignInPhase.SignedOut(SignInError.SCREEN_LOCK_NOT_SET)

        /** The longest of the messages a failed attempt shows. */
        val NO_BIOMETRIC = SignInPhase.SignedOut(SignInError.BIOMETRIC_NOT_SET)
    }
}
