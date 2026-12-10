package com.stridelikeaboss.app.signin

import android.content.Context
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertAny
import androidx.compose.ui.test.assertHasClickAction
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onChildren
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.app.R
import com.stridelikeaboss.core.auth.ApprovalUnlock
import com.stridelikeaboss.core.auth.SignInError
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

// Robolectric's legacy graphics cannot draw the screen's vector logo, and its
// default window is too short to hold the screen, so the tests run on the phone's.
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h914dp-xxhdpi")
class SignInScreenTest {
    @get:Rule
    val compose = createComposeRule()

    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val pressed = mutableListOf<String>()
    private val actions = object : SignInActions {
        override fun onSignIn() {
            pressed += "sign in"
        }

        override fun onCreateAccount() {
            pressed += "create account"
        }

        override fun onSeePlans() {
            pressed += "see plans"
        }
    }

    @Before
    fun checkAccessibility() {
        compose.enableAccessibilityChecks()
    }

    private fun show(phase: SignInPhase, unlock: ApprovalUnlock = ApprovalUnlock.BIOMETRIC) {
        compose.setContent { StrideTheme { SignInScreen(SignInUiState(phase, unlock), actions) } }
    }

    private fun string(id: Int): String = context.getString(id)

    /** A point's string as it reads on the screen, without the markers around its first words. */
    private fun point(id: Int): String = string(id).replace("**", "")

    @Test
    fun `a signed-out device sees the brand, the three points and the way in`() {
        show(SignInPhase.SignedOut())

        compose.onNode(isHeading()).assertTextEquals(string(R.string.app_name))
        compose.onNodeWithText(string(DesignR.string.sign_in_tagline)).assertIsDisplayed()
        compose.onNodeWithText(point(DesignR.string.sign_in_point_review_biometric)).assertIsDisplayed()
        compose.onNodeWithText(point(DesignR.string.sign_in_point_unblock)).assertIsDisplayed()
        compose.onNodeWithText(point(DesignR.string.sign_in_point_ready)).assertIsDisplayed()
        compose.onNodeWithText(string(DesignR.string.sign_in_note)).assertIsDisplayed()
        compose.onNodeWithText(string(DesignR.string.sign_in_locked_title)).assertDoesNotExist()
    }

    @Test
    fun `a point's marked first words are bold and its markers do not show`() {
        show(SignInPhase.SignedOut())

        val text = compose.onNodeWithText(point(DesignR.string.sign_in_point_unblock))
            .fetchSemanticsNode()
            .config[SemanticsProperties.Text]
            .single()

        assertEquals("Unblock released tasks, expired claims and failed goal hooks.", text.text)
        assertEquals(
            listOf(Triple(FontWeight.SemiBold, 0, "Unblock".length)),
            text.spanStyles.map { Triple(it.item.fontWeight, it.start, it.end) }
        )
    }

    @Test
    @Config(qualifiers = "+ja")
    fun `a language that puts the marked words mid-sentence has them bold there`() {
        show(SignInPhase.SignedOut())

        val text = compose.onNodeWithText(point(DesignR.string.sign_in_point_review_biometric))
            .fetchSemanticsNode()
            .config[SemanticsProperties.Text]
            .single()
        val bold = text.spanStyles.single()

        assertEquals(FontWeight.SemiBold, bold.item.fontWeight)
        assertEquals("レビュー", text.text.substring(bold.start, bold.end))
    }

    @Test
    fun `a device with no biometric reads that it approves with its screen lock`() {
        show(SignInPhase.SignedOut(), unlock = ApprovalUnlock.DEVICE_CREDENTIAL)

        compose.onNodeWithText(point(DesignR.string.sign_in_point_review_device_credential)).assertIsDisplayed()
        compose.onNodeWithText(point(DesignR.string.sign_in_point_review_biometric)).assertDoesNotExist()
    }

    @Test
    fun `Sign in starts a sign-in`() {
        show(SignInPhase.SignedOut())

        compose.onNodeWithText(string(DesignR.string.sign_in_action)).assertHasClickAction().performClick()

        assertEquals(listOf("sign in"), pressed)
    }

    @Test
    fun `New to Stride asks for the sign-up page`() {
        show(SignInPhase.SignedOut())

        compose.onNodeWithText(string(DesignR.string.sign_in_create_account))
            .performScrollTo()
            .assertHasClickAction()
            .performClick()

        assertEquals(listOf("create account"), pressed)
    }

    @Test
    fun `a failed attempt says why above the button`() {
        show(SignInPhase.SignedOut(SignInError.SCREEN_LOCK_NOT_SET))

        compose.onNodeWithText(string(DesignR.string.sign_in_screen_lock_required)).assertIsDisplayed()
        compose.onNodeWithText(string(DesignR.string.sign_in_action)).assertIsDisplayed()
    }

    @Test
    fun `TalkBack reads a problem out when it appears`() {
        show(SignInPhase.SignedOut(SignInError.NETWORK))

        compose.onNode(SemanticsMatcher.expectValue(SemanticsProperties.LiveRegion, LiveRegionMode.Polite))
            .onChildren()
            .assertAny(hasText(string(DesignR.string.sign_in_network_error)))
    }

    @Test
    fun `a short problem starts where the button starts, not centred above it`() {
        show(SignInPhase.SignedOut(SignInError.FAILED))

        val problem = compose
            .onNode(SemanticsMatcher.expectValue(SemanticsProperties.LiveRegion, LiveRegionMode.Polite))
            .getUnclippedBoundsInRoot()
        val button = compose.onNodeWithText(string(DesignR.string.sign_in_action)).getUnclippedBoundsInRoot()

        assertEquals(button.left, problem.left)
    }

    @Test
    fun `a cancelled attempt shows no problem`() {
        show(SignInPhase.SignedOut(SignInError.CANCELLED))

        compose.onNodeWithText(string(DesignR.string.sign_in_failed)).assertDoesNotExist()
        compose.onNodeWithText(string(DesignR.string.sign_in_network_error)).assertDoesNotExist()
        compose.onNodeWithText(string(DesignR.string.sign_in_screen_lock_required)).assertDoesNotExist()
    }

    @Test
    fun `an attempt under way says so on the button, which stays enabled`() {
        show(SignInPhase.SigningIn)

        compose.onNodeWithText(string(DesignR.string.sign_in_working)).assertIsDisplayed().assertIsEnabled()
        compose.onNodeWithText(string(DesignR.string.sign_in_action)).assertDoesNotExist()
    }

    @Test
    fun `TalkBack hears Signing in once, with no progress bar beside it`() {
        show(SignInPhase.SigningIn)

        compose.onNode(SemanticsMatcher.keyIsDefined(SemanticsProperties.ProgressBarRangeInfo)).assertDoesNotExist()
    }

    @Test
    fun `the locked panel's title is a heading beside the brand's`() {
        show(SignInPhase.Locked)

        compose.onNode(isHeading() and hasText(string(DesignR.string.sign_in_locked_title))).assertIsDisplayed()
        compose.onNode(isHeading() and hasText(string(R.string.app_name))).assertIsDisplayed()
    }

    @Test
    fun `a locked person sees the panel in the button's place, and See the plans asks for pricing`() {
        show(SignInPhase.Locked)

        compose.onNodeWithText(string(DesignR.string.sign_in_locked_title)).assertIsDisplayed()
        compose.onNodeWithText(string(DesignR.string.sign_in_locked_message)).assertIsDisplayed()
        compose.onNodeWithText(string(DesignR.string.sign_in_action)).assertDoesNotExist()
        compose.onNodeWithText(string(DesignR.string.sign_in_create_account)).assertDoesNotExist()
        compose.onNodeWithText(string(DesignR.string.sign_in_locked_action))
            .performScrollTo()
            .assertHasClickAction()
            .performClick()

        assertEquals(listOf("see plans"), pressed)
    }

    @Test
    fun `the column keeps a readable width below one and a half times the font scale`() {
        assertEquals(480.dp, signInWidth(fontScale = 1.49f))
    }

    @Test
    fun `the column is wider from one and a half times the font scale, where a line holds few words`() {
        assertEquals(640.dp, signInWidth(fontScale = 1.5f))
    }
}
