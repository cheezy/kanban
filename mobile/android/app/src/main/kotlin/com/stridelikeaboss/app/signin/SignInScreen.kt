package com.stridelikeaboss.app.signin

import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.auth.ApprovalUnlock
import com.stridelikeaboss.core.auth.SignInError
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme

/**
 * The first screen of a device that is not signed in, and of a person whose
 * plan does not include the app (the design's AndroidOnboarding artboard).
 *
 * The header and the points sit in the middle and the actions at the foot.
 * When the text outgrows the screen at large font scales the whole screen
 * scrolls, and on a tablet the column keeps a readable width.
 */
@Composable
internal fun SignInScreen(state: SignInUiState, actions: SignInActions, modifier: Modifier = Modifier) {
    Surface(modifier = modifier.fillMaxSize()) {
        BoxWithConstraints(
            contentAlignment = Alignment.TopCenter,
            modifier = Modifier
                .fillMaxSize()
                .safeDrawingPadding()
        ) {
            Column(
                modifier = Modifier
                    .widthIn(max = signInWidth(LocalDensity.current.fontScale))
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .heightIn(min = maxHeight)
            ) {
                Spacer(Modifier.weight(1f))
                Column(
                    verticalArrangement = Arrangement.spacedBy(28.dp),
                    modifier = Modifier.padding(start = 28.dp, top = 24.dp, end = 28.dp)
                ) {
                    SignInHeader()
                    SignInPoints(state.reviewPoint)
                }
                Spacer(Modifier.weight(1f))
                Box(Modifier.padding(start = 20.dp, top = 28.dp, end = 20.dp, bottom = 12.dp)) {
                    if (state.isLocked) {
                        LockedPanel(onSeePlans = actions::onSeePlans)
                    } else {
                        SignInFoot(
                            isSigningIn = state.isSigningIn,
                            problem = state.problem,
                            onSignIn = actions::onSignIn,
                            onCreateAccount = actions::onCreateAccount
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun SignInPoints(@StringRes reviewPoint: Int, modifier: Modifier = Modifier) {
    Column(verticalArrangement = Arrangement.spacedBy(16.dp), modifier = modifier) {
        SignInPoint(text = reviewPoint, dot = StrideTheme.colors.stReview)
        SignInPoint(text = DesignR.string.sign_in_point_unblock, dot = StrideTheme.colors.stBlocked)
        SignInPoint(text = DesignR.string.sign_in_point_ready, dot = StrideTheme.colors.stReady)
    }
}

/** How wide the column may run: as on iOS, wider at large font scales, where a line holds few words. */
internal fun signInWidth(fontScale: Float): Dp = if (fontScale >= LARGE_FONT_SCALE) 640.dp else 480.dp

private const val LARGE_FONT_SCALE = 1.5f

private object PreviewActions : SignInActions {
    override fun onSignIn() = Unit

    override fun onCreateAccount() = Unit

    override fun onSeePlans() = Unit
}

private val previewState = SignInUiState(SignInPhase.SignedOut(), ApprovalUnlock.BIOMETRIC)

@Preview(name = "Light")
@Composable
private fun SignInLightPreview() {
    StrideTheme(darkTheme = false) { SignInScreen(previewState, PreviewActions) }
}

@Preview(name = "Dark")
@Composable
private fun SignInDarkPreview() {
    StrideTheme(darkTheme = true) { SignInScreen(previewState, PreviewActions) }
}

@Preview(name = "Locked")
@Composable
private fun SignInLockedPreview() {
    StrideTheme { SignInScreen(previewState.copy(phase = SignInPhase.Locked), PreviewActions) }
}

@Preview(name = "A failed attempt")
@Composable
private fun SignInFailedPreview() {
    StrideTheme {
        SignInScreen(previewState.copy(phase = SignInPhase.SignedOut(SignInError.NETWORK)), PreviewActions)
    }
}

@Preview(name = "Largest text", fontScale = 2f, locale = "de")
@Composable
private fun SignInLargestTextPreview() {
    StrideTheme { SignInScreen(previewState, PreviewActions) }
}
