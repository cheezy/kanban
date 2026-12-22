package com.stridelikeaboss.feature.review

import androidx.annotation.DrawableRes
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideRadius
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.FlagChip
import com.stridelikeaboss.core.designsystem.component.SECTION_PADDING
import com.stridelikeaboss.core.designsystem.component.StrideCard
import com.stridelikeaboss.core.designsystem.component.VerdictPill
import com.stridelikeaboss.core.designsystem.component.VerdictState
import com.stridelikeaboss.core.designsystem.component.currentLocale
import com.stridelikeaboss.core.designsystem.component.textScaled
import com.stridelikeaboss.core.designsystem.component.wrapping

@Composable
internal fun SummarySection(review: ReviewContent) {
    Section(heading = stringResource(DesignR.string.review_summary), tag = ReviewTags.SUMMARY) {
        review.review.summary?.let { summary ->
            Text(text = summary, style = StrideTextStyles.cardBody.wrapping(), color = StrideTheme.colors.ink2)
        }
    }
}

/** The verdict tiles two to a row, or in [oneColumn], and the failed tiles' notes. */
@Composable
internal fun VerdictsSection(review: ReviewContent, largest: Boolean, oneColumn: Boolean = largest) {
    val locale = currentLocale()
    val rows = remember(review, oneColumn) { review.tileRows(oneColumn) }
    val passed = remember(review, locale) { review.passedText(locale) }
    Section(
        heading = stringResource(DesignR.string.review_verdicts),
        tag = ReviewTags.VERDICTS,
        meta = reviewString(passed)
    ) {
        for (row in rows) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                for (tile in row.tiles) VerdictTile(tile, largest, Modifier.weight(1f))
                repeat(row.fillers) { Spacer(Modifier.weight(1f)) }
            }
        }
        for (note in review.failedNotes) FailedNote(note)
    }
}

@Composable
private fun VerdictTile(tile: ReviewTile, largest: Boolean, modifier: Modifier) {
    val locale = currentLocale()
    val reading = reviewString(remember(tile, locale) { tile.reading(locale) })
    val look = tile.state.look()
    val tileModifier = modifier
        .heightIn(min = 40.dp)
        .background(look.fill, RoundedCornerShape(StrideRadius.md))
        .clearAndSetSemantics {
            contentDescription = reading
            testTag = ReviewTags.TILE
        }
    val label = reviewString(remember(tile, locale) { tile.label(locale) })
    if (largest) {
        Column(
            tileModifier.padding(horizontal = 12.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp)
        ) {
            TileIcon(look)
            TileText(label, look.ink)
        }
    } else {
        Row(
            tileModifier.padding(horizontal = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            TileIcon(look)
            TileText(label, look.ink, Modifier.weight(1f))
        }
    }
}

@Composable
private fun TileIcon(look: TileLook) {
    look.icon?.let { icon ->
        Icon(
            painterResource(icon),
            contentDescription = null,
            tint = look.ink,
            modifier = Modifier.size(textScaled(TILE_ICON))
        )
    }
}

@Composable
private fun TileText(text: String, color: Color, modifier: Modifier = Modifier) {
    Text(text = text, style = StrideTextStyles.buttonSmall.wrapping(), color = color, modifier = modifier)
}

@Composable
private fun FailedNote(note: String) {
    Text(
        text = note,
        style = StrideTextStyles.footnote.wrapping(),
        color = StrideTheme.colors.stBlocked,
        modifier = Modifier
            .fillMaxWidth()
            .background(StrideTheme.colors.stBlockedSoft, RoundedCornerShape(StrideRadius.md))
            .padding(horizontal = 10.dp, vertical = 8.dp)
            .testTag(ReviewTags.FAILED_NOTE)
    )
}

/** Pitfalls, project checks, security and exploratory testing: a result beside its name, or under it when [stacked]. */
@Composable
internal fun ChecksSection(review: ReviewContent, stacked: Boolean) {
    StrideCard(
        contentPadding = CHECKS_PADDING,
        spacing = 0.dp,
        modifier = Modifier.fillMaxWidth().testTag(ReviewTags.CHECKS)
    ) {
        SectionHeading(stringResource(DesignR.string.review_checks), Modifier.padding(top = 6.dp, bottom = 4.dp))
        review.pitfalls?.let { verdict ->
            CheckRow(stringResource(DesignR.string.verdict_section_pitfalls), stacked, divided = false) {
                VerdictPill(verdict, text = review.pitfallsText?.let { text -> reviewString(text) })
            }
        }
        ResultRow(DesignR.string.review_project_checks, review.checksResult(), stacked, review.checksDivided)
        ResultRow(DesignR.string.review_security, review.securityResult(), stacked, divided = true)
        ResultRow(DesignR.string.review_exploratory, review.exploratoryResult(), stacked, divided = true)
    }
}

@Composable
private fun ResultRow(label: Int, result: ReviewResult, stacked: Boolean, divided: Boolean) {
    CheckRow(stringResource(label), stacked, divided) {
        Text(
            text = reviewString(result.text),
            style = (if (result.strong) StrideTextStyles.buttonSmall else StrideTextStyles.subheadline).wrapping(),
            color = result.tone.ink()
        )
    }
}

/** A check's name and result on one row, or [stacked], the result under the name. */
@Composable
private fun CheckRow(name: String, stacked: Boolean, divided: Boolean, value: @Composable () -> Unit) {
    val line = if (divided) Modifier.topLine(StrideTheme.colors.line) else Modifier
    val rowModifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}.testTag(ReviewTags.CHECK_ROW)
    val nameText = @Composable { CheckName(name) }
    if (stacked) {
        Column(rowModifier.then(line).padding(vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            nameText()
            value()
        }
    } else {
        Row(
            rowModifier.heightIn(min = 36.dp).then(line),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Box(Modifier.weight(1f)) { nameText() }
            value()
        }
    }
}

@Composable
private fun CheckName(name: String) {
    Text(text = name, style = StrideTextStyles.subheadline.wrapping(), color = MaterialTheme.colorScheme.onSurface)
}

/**
 * The changed files, flagged ones first; a row opens only when the server
 * stored its diff. A [stacked] row gives the path a line of its own, as the
 * tablet's narrow spec does, where the row of [shownPath] is marked.
 */
@Composable
internal fun FilesSection(
    review: ReviewContent,
    largest: Boolean,
    onOpenFile: (ReviewFileRow) -> Unit,
    stacked: Boolean = false,
    shownPath: String? = null
) {
    StrideCard(
        contentPadding = SECTION_PADDING,
        spacing = 2.dp,
        modifier = Modifier.fillMaxWidth().testTag(ReviewTags.FILES)
    ) {
        FlowRow(
            modifier = Modifier.fillMaxWidth().padding(bottom = 4.dp),
            horizontalArrangement = Arrangement.spacedBy(HEADING_GAP / 2),
            itemVerticalAlignment = Alignment.CenterVertically
        ) {
            SectionHeading(reviewString(review.filesText))
            if (review.hasFlaggedFiles) {
                Spacer(Modifier.weight(1f))
                Text(
                    text = stringResource(DesignR.string.review_flagged_first),
                    style = StrideTextStyles.footnote.wrapping(),
                    color = StrideTheme.colors.ink3
                )
            }
        }
        review.files.forEachIndexed { index, row ->
            FileRow(row, stacked || largest, divided = index > 0, row.isShown(shownPath), onOpenFile)
        }
    }
}

/** One file, read as one sentence; its parts flow onto more lines when [stacked]. The [shown] one has a bar. */
@Composable
private fun FileRow(
    row: ReviewFileRow,
    stacked: Boolean,
    divided: Boolean,
    shown: Boolean,
    onOpenFile: (ReviewFileRow) -> Unit
) {
    val reading = reviewString(remember(row) { row.reading() })
    val opening = if (row.opens) Modifier.clickable(role = Role.Button) { onOpenFile(row) } else Modifier
    val line = if (divided) Modifier.topLine(StrideTheme.colors.line) else Modifier
    val modifier = Modifier
        .fillMaxWidth()
        .heightIn(min = FILE_ROW_HEIGHT)
        .testTag(ReviewTags.FILE_ROW)
        .then(opening)
        .clearAndSetSemantics {
            contentDescription = reading
            if (shown) selected = true
        }
        .then(line)
        .then(if (shown) Modifier.shownBar(MaterialTheme.colorScheme.primary) else Modifier)
    if (stacked) {
        FlowRow(
            modifier = modifier.padding(vertical = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
            itemVerticalAlignment = Alignment.CenterVertically
        ) { FileRowParts(row, Modifier.fillMaxWidth(), lines = Int.MAX_VALUE) }
    } else {
        Row(
            modifier = modifier,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically
        ) { FileRowParts(row, Modifier.weight(1f), lines = 1) }
    }
}

/** The flag, the path, the counts and the chevron; the path is one line ending in an ellipsis below the largest sizes. */
@Composable
private fun FileRowParts(row: ReviewFileRow, pathModifier: Modifier, lines: Int) {
    val colors = StrideTheme.colors
    val locale = currentLocale()
    if (row.file.flagged) FlagChip(stringResource(DesignR.string.review_flagged))
    Text(
        text = row.file.path,
        style = StrideTextStyles.detailMono.wrapping(),
        color = colors.ink,
        maxLines = lines,
        overflow = TextOverflow.Ellipsis,
        modifier = pathModifier
    )
    val added = remember(row, locale) { row.addedText(locale) }
    val removed = remember(row, locale) { row.removedText(locale) }
    added?.let { text -> Text(text = text, style = StrideTextStyles.code, color = colors.stDone) }
    removed?.let { text ->
        Text(text = text, style = StrideTextStyles.code, color = colors.stBlocked)
    }
    if (row.opens) {
        Icon(
            painterResource(R.drawable.ic_review_chevron),
            contentDescription = null,
            tint = colors.ink3,
            modifier = Modifier.size(textScaled(CHEVRON))
        )
    }
}

/** A section's card with its capitals heading and, beside it, a quiet note. */
@Composable
private fun Section(heading: String, tag: String, meta: String? = null, content: @Composable ColumnScope.() -> Unit) {
    StrideCard(contentPadding = SECTION_PADDING, spacing = 8.dp, modifier = Modifier.fillMaxWidth().testTag(tag)) {
        FlowRow(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(HEADING_GAP / 2),
            itemVerticalAlignment = Alignment.CenterVertically
        ) {
            SectionHeading(heading)
            meta?.let { text ->
                Spacer(Modifier.weight(1f))
                Text(text = text, style = StrideTextStyles.footnote.wrapping(), color = StrideTheme.colors.ink3)
            }
        }
        content()
    }
}

/** The design's `.ucase` heading: the label style in capitals, read as a heading. */
@Composable
internal fun SectionHeading(text: String, modifier: Modifier = Modifier) {
    Text(
        text = text.uppercase(currentLocale()),
        style = StrideTextStyles.label.wrapping(),
        color = StrideTheme.colors.ink3,
        modifier = modifier.semantics { heading() }
    )
}

/** A verdict tile's fill, ink and icon. */
private class TileLook(val fill: Color, val ink: Color, @param:DrawableRes val icon: Int?)

@Composable
private fun VerdictState.look(): TileLook {
    val colors = StrideTheme.colors
    return when (this) {
        VerdictState.Passed -> TileLook(colors.stDoneSoft, colors.stDone, R.drawable.ic_review_check)
        VerdictState.Failed -> TileLook(colors.stBlockedSoft, colors.stBlocked, R.drawable.ic_review_cross)
        VerdictState.NotAssessed -> TileLook(colors.surface2, colors.ink3, null)
    }
}

@Composable
private fun ReviewTone.ink(): Color {
    val colors = StrideTheme.colors
    return when (this) {
        ReviewTone.DONE -> colors.stDone
        ReviewTone.BLOCKED -> colors.stBlocked
        ReviewTone.DOING -> colors.stDoing
        ReviewTone.QUIET -> colors.ink2
    }
}

/** The checks card's `padding-block: 6px` inside the section's border, its sides the section's own. */
private val CHECKS_PADDING = PaddingValues(horizontal = 1.dp + 14.dp, vertical = 1.dp + 6.dp)

private const val TILE_ICON = 14f
private const val CHEVRON = 14f

/**
 * The board's 44 high `.file` row grown by 2, so with the 2 dp gap each row's 48 dp touch area ends where the next
 * begins: at 44 the two overlapped, and the emulator's accessibility check measured the upper one as 46.
 */
private val FILE_ROW_HEIGHT = 46.dp

/** The board's `.row` gap of 8 between a heading and its note, split around the `Spacer` that pushes the note to the end. */
private val HEADING_GAP = 8.dp

/** A bar on the start edge of the file shown beside the spec, which keeps every ink on the card's own surface. */
private fun Modifier.shownBar(color: Color): Modifier = drawWithContent {
    drawContent()
    val width = SHOWN_BAR.toPx()
    val start = if (layoutDirection == LayoutDirection.Ltr) 0f else size.width - width
    val inset = 6.dp.toPx()
    drawRoundRect(color, Offset(start, inset), Size(width, size.height - 2 * inset), CornerRadius(width / 2))
}.padding(start = SHOWN_BAR + 7.dp)

private val SHOWN_BAR = 3.dp

/** The board's `border-top` on a border-box row: a 1 dp line drawn inside the row's own height. */
internal fun Modifier.topLine(color: Color): Modifier =
    drawBehind { drawRect(color, size = Size(size.width, 1.dp.toPx())) }.padding(top = 1.dp)
