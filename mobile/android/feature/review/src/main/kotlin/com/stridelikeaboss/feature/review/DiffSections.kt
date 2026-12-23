package com.stridelikeaboss.feature.review

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideRadius
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.DiffLine
import com.stridelikeaboss.core.designsystem.component.FlagChip
import com.stridelikeaboss.core.designsystem.component.currentLocale
import com.stridelikeaboss.core.designsystem.component.wrapping

/** The file's blocks: header, the whole file's notes, the code box with its lines and inline notes, then the notices. */
internal fun LazyListScope.fileItems(content: DiffContent, page: DiffPageUi) {
    item(key = "header") { DiffHeader(content, page) }
    items(content.fileNotes.size, key = { number -> "file-note-$number" }) { number ->
        FileNote(content.fileNotes[number])
    }
    if (content.isEmpty) {
        item(key = "empty") { EmptyCode(content) }
    } else {
        item(key = "code-top") { CodeCap(CodeEdge.TOP, content) }
        items(content.rows, key = { row -> row.key }) { row -> CodeRow(row) }
        item(key = "code-bottom") { CodeCap(CodeEdge.BOTTOM, null) }
    }
    if (content.isCapped) item(key = "capped") { Capped() }
    item(key = "footer") { Footer() }
}

/** The flag, the counts, the language and the file's place, then the whole path. */
@Composable
private fun DiffHeader(content: DiffContent, page: DiffPageUi) {
    val colors = StrideTheme.colors
    val locale = currentLocale()
    val added = remember(content, locale) { content.addedText(locale) }
    val removed = remember(content, locale) { content.removedText(locale) }
    val position = remember(page, locale) { page.positionText(locale) }
    Column(
        modifier = Modifier.fillMaxWidth().padding(start = 2.dp, end = 2.dp, top = 2.dp).testTag(DiffTags.HEADER),
        verticalArrangement = Arrangement.spacedBy(6.dp)
    ) {
        FlowRow(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
            itemVerticalAlignment = Alignment.CenterVertically
        ) {
            if (content.diff.flagged) FlagChip(stringResource(DesignR.string.review_flagged))
            Count(added, content.addedReading, colors.stDone)
            Count(removed, content.removedReading, colors.stBlocked)
            content.language?.let { language ->
                Text(text = stringResource(language), style = StrideTextStyles.footnote.wrapping(), color = colors.ink3)
            }
            Text(text = reviewString(position), style = StrideTextStyles.code, color = colors.ink3)
        }
        Text(text = content.diff.path, style = StrideTextStyles.detailMono.wrapping(), color = colors.ink2)
    }
}

/** "+3" in its status colour, read as "3 lines added". */
@Composable
private fun Count(text: String?, reading: ReviewText?, color: Color) {
    if (text == null) return
    val spoken = reading?.let { words -> reviewString(words) }.orEmpty()
    Text(
        text = text,
        style = StrideTextStyles.code,
        color = color,
        modifier = Modifier.clearAndSetSemantics { contentDescription = spoken }
    )
}

/** A note on the whole file, above the code: the reviewer in bold, then the note as the server sent it. */
@Composable
private fun FileNote(note: DiffNote) {
    val colors = StrideTheme.colors
    Text(
        text = noteText(note),
        style = StrideTextStyles.diffNote.wrapping(),
        color = colors.stBlocked,
        modifier = Modifier
            .padding(top = BLOCK_GAP)
            .fillMaxWidth()
            .background(colors.stBlockedSoft, RoundedCornerShape(StrideRadius.lg))
            .padding(horizontal = 10.dp, vertical = 8.dp)
            .testTag(DiffTags.FILE_NOTE)
    )
}

@Composable
private fun noteText(note: DiffNote) = boldReviewer(reviewString(note.label), stringResource(note.reviewer.label))

/** Where in the `.code` box an item sits, which decides the edges it draws. */
private enum class CodeEdge(val top: Boolean, val bottom: Boolean) {
    TOP(top = true, bottom = false),
    MIDDLE(top = false, bottom = false),
    BOTTOM(top = false, bottom = true),
    WHOLE(top = true, bottom = true)
}

/** The box's 7 dp (its padding and border) above its first line, which TalkBack reads as the box's name, or below its last. */
@Composable
private fun CodeCap(edge: CodeEdge, content: DiffContent?) {
    val region = content?.let { file -> reviewString(file.region) }
    val label = if (region == null) {
        Modifier
    } else {
        Modifier.semantics {
            contentDescription = region
            heading()
        }
    }
    Spacer(
        Modifier
            .padding(top = if (edge.top) BLOCK_GAP else 0.dp)
            .codeBox(edge)
            .fillMaxWidth()
            .height(CODE_PADDING + BORDER)
            .then(label)
            .testTag(DiffTags.CODE)
    )
}

@Composable
private fun CodeRow(row: DiffRow) {
    Box(Modifier.codeBox(CodeEdge.MIDDLE).padding(horizontal = BORDER)) {
        when (row) {
            is DiffRow.Line -> DiffLine(row.content, Modifier.testTag(DiffTags.LINE))
            is DiffRow.Note -> InlineNote(row.note)
        }
    }
}

/** A note under the line it names, inset past the line numbers, between hairlines. */
@Composable
private fun InlineNote(note: DiffNote) {
    val colors = StrideTheme.colors
    Text(
        text = noteText(note),
        style = StrideTextStyles.diffNote.wrapping(),
        color = colors.stBlocked,
        modifier = Modifier
            .fillMaxWidth()
            .background(colors.stBlockedSoft)
            .drawBehind {
                val stroke = BORDER.toPx()
                drawLine(colors.line, Offset(0f, stroke / 2), Offset(size.width, stroke / 2), stroke)
                drawLine(
                    colors.line,
                    Offset(0f, size.height - stroke / 2),
                    Offset(size.width, size.height - stroke / 2),
                    stroke
                )
            }
            .padding(start = 40.dp, end = 10.dp, top = 8.dp + BORDER, bottom = 8.dp + BORDER)
            .testTag(DiffTags.INLINE_NOTE)
    )
}

/** A file with no lines, as a binary file has: the box holds the empty sentence. */
@Composable
private fun EmptyCode(content: DiffContent) {
    val region = reviewString(content.region)
    Box(
        Modifier
            .padding(top = BLOCK_GAP)
            .codeBox(CodeEdge.WHOLE)
            .fillMaxWidth()
            .padding(vertical = CODE_PADDING + BORDER)
            .semantics { contentDescription = region }
            .testTag(DiffTags.CODE)
    ) {
        Text(
            text = stringResource(DesignR.string.diff_empty),
            style = StrideTextStyles.diffNote.wrapping(),
            color = StrideTheme.colors.ink2,
            modifier = Modifier.padding(horizontal = 12.dp + BORDER).testTag(DiffTags.EMPTY)
        )
    }
}

@Composable
private fun Capped() {
    Text(
        text = stringResource(DesignR.string.diff_capped),
        style = StrideTextStyles.diffNote.wrapping(),
        color = StrideTheme.colors.ink2,
        modifier = Modifier.padding(top = BLOCK_GAP, start = 2.dp, end = 2.dp).testTag(DiffTags.CAPPED)
    )
}

@Composable
private fun Footer() {
    Text(
        text = stringResource(DesignR.string.diff_footer),
        style = StrideTextStyles.footnote.wrapping(),
        color = StrideTheme.colors.ink3,
        modifier = Modifier.padding(top = BLOCK_GAP, start = 2.dp, end = 2.dp).testTag(DiffTags.FOOTER)
    )
}

/**
 * The `.code` box's part behind one item: its surface and its line edge, with
 * the rounded corners only where [edge] closes the box, so the items read as
 * one box. The edge runs on past an open side, where the item clips it.
 */
@Composable
private fun Modifier.codeBox(edge: CodeEdge): Modifier {
    val fill = MaterialTheme.colorScheme.surfaceContainerLow
    val line = StrideTheme.colors.line
    return clipToBounds().drawBehind {
        val radius = StrideRadius.lg.toPx()
        val stroke = BORDER.toPx()
        val top = if (edge.top) 0f else -(radius + stroke)
        val bottom = if (edge.bottom) size.height else size.height + radius + stroke
        val corner = CornerRadius(radius)
        drawRoundRect(fill, Offset(0f, top), Size(size.width, bottom - top), corner)
        drawRoundRect(
            line,
            Offset(stroke / 2, top + stroke / 2),
            Size(size.width - stroke, bottom - top - stroke),
            corner,
            style = Stroke(stroke)
        )
    }
}

/** Sunken blocks in the shape of the header and the code, read as one label. */
@Composable
internal fun DiffSkeleton() {
    val label = stringResource(DesignR.string.diff_loading)
    Column(
        modifier = Modifier.fillMaxWidth().clearAndSetSemantics {
            contentDescription = label
            testTag = DiffTags.LOADING
        },
        verticalArrangement = Arrangement.spacedBy(BLOCK_GAP)
    ) {
        for (height in SKELETON_HEIGHTS) {
            Box(
                Modifier
                    .fillMaxWidth()
                    .height(height)
                    .background(StrideTheme.colors.surfaceSunken, MaterialTheme.shapes.large)
            )
        }
    }
}

/** The file, or its review, is no longer in the person's hands. */
@Composable
internal fun FileGone() {
    Text(
        text = stringResource(DesignR.string.diff_file_gone),
        color = StrideTheme.colors.ink2,
        style = MaterialTheme.typography.bodyLarge.wrapping(),
        textAlign = TextAlign.Center,
        modifier = Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 64.dp).testTag(DiffTags.GONE)
    )
}

private val BORDER: Dp = 1.dp
private val CODE_PADDING: Dp = 6.dp
private val SKELETON_HEIGHTS = listOf(48.dp, 240.dp)
