package com.stridelikeaboss.feature.now

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.InlineTextContent
import androidx.compose.foundation.text.appendInlineContent
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.Placeholder
import androidx.compose.ui.text.PlaceholderVerticalAlign
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideRadius
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.AgentAvatar
import com.stridelikeaboss.core.designsystem.component.AgentAvatarContent
import com.stridelikeaboss.core.designsystem.component.AvatarSize
import com.stridelikeaboss.core.designsystem.component.DecisionCard
import com.stridelikeaboss.core.designsystem.component.StrideCard
import com.stridelikeaboss.core.designsystem.component.currentLocale
import com.stridelikeaboss.core.designsystem.component.textScaled
import com.stridelikeaboss.core.designsystem.component.wrapping

/** The card for [card]'s kind, as the AndroidMain board draws it; [NowCard] decides what it shows. */
@Composable
internal fun NowCardView(
    card: NowCard,
    isOffline: Boolean,
    moving: Boolean,
    onAction: (NowCard, NowAction) -> Unit,
    onOpenBoard: (NowCard) -> Unit
) {
    val detail = card.detail
    if (detail is NowCardDetail.ReadyEmpty) {
        ReadyEmptyCard(card, detail, isOffline) { onOpenBoard(card) }
        return
    }
    val actions: (@Composable RowScope.() -> Unit)? =
        if (card.showsButtons) {
            { NowCardButtons(card, isOffline, moving) { action -> onAction(card, action) } }
        } else {
            null
        }
    DecisionCard(
        content = card.content,
        onClick = if (card.opensReview(isOffline)) ({ onAction(card, NowAction.OPEN_REVIEW) }) else null,
        detail = detailSlot(detail),
        actions = actions
    )
}

private fun detailSlot(detail: NowCardDetail): (@Composable () -> Unit)? = when (detail) {
    is NowCardDetail.Released -> detail.quote?.let { quote -> { ReleasedQuote(quote, detail.agent) } }
    is NowCardDetail.ClaimExpired -> ({ ClaimExpiredSentence(detail.sentence) })
    is NowCardDetail.HookFailed -> ({ HookFailedQuote(detail) })
    NowCardDetail.Review, is NowCardDetail.ReadyEmpty -> null
}

/** A card's buttons, sharing the row, and under them why they wait when [NowCard.needsConnection] says so. */
@Composable
private fun RowScope.NowCardButtons(card: NowCard, isOffline: Boolean, moving: Boolean, onAction: (NowAction) -> Unit) {
    card.buttons.forEach { action ->
        NowButton(
            action = action,
            small = card.smallButtons,
            enabled = card.canTap(action, isOffline, moving),
            needsConnection = card.needsConnection(isOffline),
            onClick = { onAction(action) },
            modifier = Modifier.weight(1f)
        )
    }
    if (card.needsConnection(isOffline)) NeedsConnection(Modifier.fillMaxWidth())
}

@Composable
private fun NeedsConnection(modifier: Modifier = Modifier) {
    Text(
        text = stringResource(DesignR.string.now_needs_connection),
        color = StrideTheme.colors.ink3,
        style = MaterialTheme.typography.bodySmall.wrapping(),
        // Each button already says it, so TalkBack reads it once per button and not here.
        modifier = modifier.clearAndSetSemantics {}
    )
}

/** The design's `.quote`: the agent's avatar inline at its start, the text wrapping under it. */
@Composable
private fun ReleasedQuote(quote: NowText, agent: AgentAvatarContent?) {
    val sentence = nowString(quote)
    val text = remember(sentence, agent) {
        buildAnnotatedString {
            if (agent != null) appendInlineContent(AVATAR)
            append(sentence)
        }
    }
    val inline = agent?.let { content ->
        mapOf(
            AVATAR to InlineTextContent(
                // In the quote's em, so it grows with the initials: Android scales 22 sp less than it does their 10.
                Placeholder(
                    width = ((AVATAR_SIDE + AVATAR_GAP) / StrideTextStyles.detail.fontSize.value).em,
                    height = (AVATAR_SIDE / StrideTextStyles.detail.fontSize.value).em,
                    placeholderVerticalAlign = PlaceholderVerticalAlign.TextCenter
                )
            ) {
                // The quote is read as its words; the avatar is the agent the card already names.
                Box(Modifier.clearAndSetSemantics {}) { AgentAvatar(content, size = AvatarSize.Small) }
            }
        )
    }.orEmpty()
    NowQuote(text, StrideTextStyles.detail, inline)
}

/** The hook's line in a `.quote`, in the mono face. */
@Composable
private fun HookFailedQuote(detail: NowCardDetail.HookFailed) {
    val locale = currentLocale()
    val sentence = nowString(remember(detail, locale) { detail.sentence(locale) })
    NowQuote(AnnotatedString(sentence), StrideTextStyles.detailMono)
}

@Composable
private fun NowQuote(text: AnnotatedString, style: TextStyle, inline: Map<String, InlineTextContent> = emptyMap()) {
    Text(
        text = text,
        color = StrideTheme.colors.ink2,
        style = style.wrapping(),
        inlineContent = inline,
        modifier = Modifier
            .fillMaxWidth()
            .background(StrideTheme.colors.surfaceSunken, RoundedCornerShape(StrideRadius.md))
            .padding(horizontal = 10.dp, vertical = 8.dp)
    )
}

/** The design's `.meta` sentence, its emphasis in the darker ink. */
@Composable
private fun ClaimExpiredSentence(sentence: NowText) {
    val colors = StrideTheme.colors
    val shown = nowString(sentence)
    val text = remember(shown, sentence.emphasis, colors.ink2) {
        emphasise(shown, sentence.emphasis.orEmpty(), SpanStyle(color = colors.ink2))
    }
    Text(text = text, color = colors.ink3, style = StrideTextStyles.detail.wrapping())
}

/** [sentence] with the first [name] in it drawn in [style]; the name is plain text, never a link. */
internal fun emphasise(sentence: String, name: String, style: SpanStyle): AnnotatedString = buildAnnotatedString {
    append(sentence)
    val start = sentence.indexOf(name)
    if (name.isNotEmpty() && start >= 0) addStyle(style, start, start + name.length)
}

/** A board whose Ready column is empty, as one row; [NowCard] decides whether it opens the board. */
@Composable
private fun ReadyEmptyCard(card: NowCard, detail: NowCardDetail.ReadyEmpty, isOffline: Boolean, onOpen: () -> Unit) {
    val colors = StrideTheme.colors
    val heading = stringResource(DesignR.string.now_ready_empty_board, detail.board)
    val body = stringResource(
        DesignR.string.now_ready_empty_body,
        pluralStringResource(DesignR.plurals.now_idle_agents, detail.idleAgents, detail.idleAgents),
        pluralStringResource(DesignR.plurals.now_backlog_tasks, detail.backlogCount, detail.backlogCount)
    )
    StrideCard(onClick = if (card.opensBoard(isOffline)) onOpen else null) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Row(
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Box(Modifier.size(textScaled(KIND_DOT)).background(colors.stBacklog, CircleShape))
                    Text(
                        text = heading.uppercase(currentLocale()),
                        color = colors.ink3,
                        style = StrideTextStyles.label.wrapping()
                    )
                }
                Text(text = body, color = colors.ink, style = StrideTextStyles.cardBody.wrapping())
                if (card.needsConnection(isOffline)) NeedsConnection()
            }
            if (card.showsChevron) {
                Icon(
                    painter = painterResource(R.drawable.ic_now_chevron),
                    contentDescription = null,
                    tint = colors.ink3,
                    modifier = Modifier.size(textScaled(CHEVRON))
                )
            }
        }
    }
}

private const val AVATAR = "avatar"
private const val AVATAR_SIDE = 22f
private const val AVATAR_GAP = 6f
private const val KIND_DOT = 7f
private const val CHEVRON = 20f
