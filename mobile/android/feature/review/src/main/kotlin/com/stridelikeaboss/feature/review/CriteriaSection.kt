package com.stridelikeaboss.feature.review

import androidx.annotation.DrawableRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.SECTION_PADDING
import com.stridelikeaboss.core.designsystem.component.StrideCard
import com.stridelikeaboss.core.designsystem.component.VerdictState
import com.stridelikeaboss.core.designsystem.component.currentLocale
import com.stridelikeaboss.core.designsystem.component.textScaled
import com.stridelikeaboss.core.designsystem.component.wrapping

/** The tablet spec's acceptance criteria, a `.crit` row for a line, under how many the reviewer found met. */
@Composable
internal fun CriteriaSection(review: ReviewContent, largest: Boolean) {
    val locale = currentLocale()
    val met = remember(review, locale) { review.criteriaMetText(locale) }
    StrideCard(
        contentPadding = SECTION_PADDING,
        spacing = 2.dp,
        modifier = Modifier.fillMaxWidth()
    ) {
        FlowRow(
            modifier = Modifier.fillMaxWidth().padding(bottom = 4.dp),
            horizontalArrangement = Arrangement.spacedBy(4.dp),
            itemVerticalAlignment = Alignment.CenterVertically
        ) {
            SectionHeading(stringResource(DesignR.string.task_criteria))
            met?.let { text ->
                Spacer(Modifier.weight(1f))
                Text(
                    text = reviewString(text),
                    style = StrideTextStyles.footnote.wrapping(),
                    color = StrideTheme.colors.ink3
                )
            }
        }
        review.criteria.forEachIndexed { index, line -> CriterionRow(line, largest, divided = index > 0) }
    }
}

/** A criterion beside its status icon, whose word TalkBack reads first; under it at the largest sizes. */
@Composable
private fun CriterionRow(line: CriterionLine, largest: Boolean, divided: Boolean) {
    val word = reviewString(line.word)
    val look = line.state.criterionLook()
    val rule = if (divided) Modifier.topLine(StrideTheme.colors.line) else Modifier
    val row = Modifier
        .fillMaxWidth()
        .semantics(mergeDescendants = true) {}
        .testTag(ReviewWorkspaceTags.CRITERION)
        .then(rule)
        .padding(vertical = 6.dp)
    val icon = @Composable { modifier: Modifier ->
        Icon(
            painterResource(look.icon),
            contentDescription = null,
            tint = look.ink,
            modifier = modifier.size(textScaled(CRITERION_ICON)).semantics { contentDescription = word }
        )
    }
    val text = @Composable { modifier: Modifier ->
        Text(
            text = line.text,
            style = StrideTextStyles.detail.wrapping(),
            color = StrideTheme.colors.ink2,
            modifier = modifier
        )
    }
    if (largest) {
        Column(row, verticalArrangement = Arrangement.spacedBy(4.dp)) {
            icon(Modifier)
            text(Modifier.fillMaxWidth())
        }
    } else {
        Row(row, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            icon(Modifier.padding(top = 3.dp))
            text(Modifier.weight(1f))
        }
    }
}

/** A criterion's status icon and its colour. */
private class CriterionLook(@param:DrawableRes val icon: Int, val ink: Color)

@Composable
private fun VerdictState.criterionLook(): CriterionLook {
    val colors = StrideTheme.colors
    return when (this) {
        VerdictState.Passed -> CriterionLook(R.drawable.ic_review_check, colors.stDone)
        VerdictState.Failed -> CriterionLook(R.drawable.ic_review_cross, colors.stBlocked)
        VerdictState.NotAssessed -> CriterionLook(R.drawable.ic_review_dash, colors.ink3)
    }
}

private const val CRITERION_ICON = 14f
