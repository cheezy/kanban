package com.stridelikeaboss.app.signin

import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.app.R
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideButtonDefaults
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.wrapping

/** The Sign in button, why the last attempt failed, what the button opens, and the way to an account. */
@Composable
internal fun SignInFoot(
    isSigningIn: Boolean,
    @StringRes problem: Int?,
    onSignIn: () -> Unit,
    onCreateAccount: () -> Unit,
    modifier: Modifier = Modifier
) {
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp),
        modifier = modifier
    ) {
        if (problem != null) SignInProblem(problem)

        // Not disabled while signing in, which would grey out the label; the
        // view model ignores a second press.
        Button(
            onClick = onSignIn,
            colors = StrideButtonDefaults.mainColors(),
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 52.dp)
        ) {
            if (isSigningIn) {
                CircularProgressIndicator(
                    color = LocalContentColor.current,
                    strokeWidth = 2.dp,
                    modifier = Modifier
                        .size(18.dp)
                        .clearAndSetSemantics {}
                )
                Spacer(Modifier.width(8.dp))
            }
            Text(
                text = stringResource(
                    if (isSigningIn) DesignR.string.sign_in_working else DesignR.string.sign_in_action
                ),
                style = MaterialTheme.typography.titleMedium.wrapping(),
                textAlign = TextAlign.Center
            )
        }

        Text(
            text = stringResource(DesignR.string.sign_in_note),
            style = MaterialTheme.typography.bodySmall.wrapping(),
            color = StrideTheme.colors.ink3,
            textAlign = TextAlign.Center
        )

        // In the text colour and underlined, as on iOS, rather than the accent.
        TextButton(
            onClick = onCreateAccount,
            colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.onSurface)
        ) {
            Text(
                text = stringResource(DesignR.string.sign_in_create_account),
                fontWeight = FontWeight.SemiBold,
                style = MaterialTheme.typography.bodyLarge.wrapping(),
                textDecoration = TextDecoration.Underline,
                textAlign = TextAlign.Center
            )
        }
    }
}

/**
 * Why the last attempt failed. The text carries the meaning and the icon only
 * draws the eye; TalkBack reads it out when it appears or changes.
 */
@Composable
internal fun SignInProblem(@StringRes text: Int, modifier: Modifier = Modifier) {
    Row(
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.Top,
        modifier = modifier
            .fillMaxWidth()
            .semantics { liveRegion = LiveRegionMode.Polite }
    ) {
        Icon(
            painter = painterResource(R.drawable.ic_sign_in_problem),
            contentDescription = null,
            tint = MaterialTheme.colorScheme.error,
            modifier = Modifier.size(20.dp)
        )
        Text(text = stringResource(text), style = MaterialTheme.typography.titleSmall.wrapping())
    }
}
