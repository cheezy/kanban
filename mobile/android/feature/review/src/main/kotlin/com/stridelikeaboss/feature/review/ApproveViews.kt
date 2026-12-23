package com.stridelikeaboss.feature.review

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideRadius
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.StatusTone
import com.stridelikeaboss.core.designsystem.component.StrideNotice
import com.stridelikeaboss.core.designsystem.component.currentLocale
import com.stridelikeaboss.core.designsystem.component.textScaled
import com.stridelikeaboss.core.designsystem.component.wrapping

/**
 * AndroidApprove's Approved `.toast`: ink, with the tasks it lets start and
 * Next, announced when it appears. It floats at [elevation], or lies flat in
 * the tablet's workspace, where it covers nothing.
 */
@Composable
internal fun ApprovedToast(
    notice: ApprovedNotice,
    onNext: () -> Unit,
    modifier: Modifier = Modifier,
    elevation: Dp = TOAST_ELEVATION
) {
    val locale = currentLocale()
    val text = remember(notice, locale) { notice.text(locale) }
    Surface(
        shape = RoundedCornerShape(StrideRadius.sm),
        color = StrideTheme.colors.ink,
        contentColor = MaterialTheme.colorScheme.surfaceContainerLow,
        shadowElevation = elevation,
        modifier = modifier.fillMaxWidth().testTag(ReviewTags.APPROVED)
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 14.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Icon(
                painter = painterResource(DesignR.drawable.ic_check),
                contentDescription = null,
                tint = StrideTheme.colors.stDoneSoft,
                modifier = Modifier.size(textScaled(ICON))
            )
            Text(
                text = reviewString(text),
                style = MaterialTheme.typography.bodyMedium.wrapping(),
                modifier = Modifier.weight(1f).semantics { liveRegion = LiveRegionMode.Polite }
            )
            TextButton(
                onClick = onNext,
                colors = ButtonDefaults.textButtonColors(contentColor = LocalContentColor.current),
                modifier = Modifier.heightIn(min = 48.dp).testTag(ReviewTags.NEXT)
            ) {
                Text(
                    text = stringResource(DesignR.string.review_next),
                    style = MaterialTheme.typography.labelLarge.wrapping(),
                    textDecoration = TextDecoration.Underline
                )
            }
        }
    }
}

/** AndroidPlanRequired's notice: the app is part of the Organization plan, with See the plans and Close. */
@Composable
internal fun PlanNotice( // lesson-ok: names the board's StrideNotice, which draws it
    onSeePlans: () -> Unit,
    onClose: () -> Unit,
    modifier: Modifier = Modifier
) {
    StrideNotice(
        text = stringResource(DesignR.string.sign_in_locked_title),
        icon = R.drawable.ic_review_plan,
        tone = StatusTone.Blocked,
        modifier = modifier.testTag(ReviewTags.PLAN),
        onClose = onClose,
        action = { PlansLink(onSeePlans) }
    )
}

/**
 * The notice's `.link`: See the plans with its arrow, in the accent ink, in a
 * 48 dp target. It is square: with no padding, a pill's corners cut large text.
 */
@Composable
private fun PlansLink(onSeePlans: () -> Unit) {
    TextButton(
        onClick = onSeePlans,
        shape = RectangleShape,
        contentPadding = PaddingValues(0.dp),
        modifier = Modifier.heightIn(min = 48.dp).testTag(ReviewTags.SEE_PLANS)
    ) {
        Text(
            text = stringResource(DesignR.string.sign_in_locked_action),
            style = MaterialTheme.typography.labelLarge.wrapping()
        )
        Spacer(Modifier.size(6.dp))
        Icon(
            painter = painterResource(R.drawable.ic_review_external),
            contentDescription = null,
            modifier = Modifier.size(textScaled(LINK_ICON))
        )
    }
}

/** AndroidLarge's guard: too large to approve on a phone, how large, and where to approve it instead. */
@Composable
internal fun LargeChangeNotice(size: ReviewText) { // lesson-ok: names the board's StrideNotice, which draws it
    StrideNotice(
        text = reviewString(size),
        icon = R.drawable.ic_review_desktop,
        tone = StatusTone.Doing,
        title = stringResource(DesignR.string.review_queue_too_large_phone),
        detail = stringResource(DesignR.string.review_large_hint),
        modifier = Modifier.testTag(ReviewTags.LARGE)
    )
}

/** Why the last approval did not go through, until Close or the next tap of Approve. */
@Composable
internal fun ApproveProblemNotice( // lesson-ok: names the board's StrideNotice, which draws it
    problem: ReviewText,
    onClose: () -> Unit
) {
    StrideNotice(
        text = reviewString(problem),
        icon = DesignR.drawable.ic_warning,
        tone = StatusTone.Review,
        modifier = Modifier.testTag(ReviewTags.PROBLEM),
        onClose = onClose
    )
}

/** How high a decision's toast floats over the phone's list. */
internal val TOAST_ELEVATION = 6.dp

private const val ICON = 20f
private const val LINK_ICON = 14f
