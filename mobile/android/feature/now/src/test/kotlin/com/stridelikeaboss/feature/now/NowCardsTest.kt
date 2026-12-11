package com.stridelikeaboss.feature.now

import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.font.FontWeight
import com.stridelikeaboss.core.data.DecisionAction
import com.stridelikeaboss.core.data.DecisionDetail
import com.stridelikeaboss.core.designsystem.component.AgentAvatarContent
import com.stridelikeaboss.core.designsystem.component.DecisionKind
import com.stridelikeaboss.core.designsystem.component.Priority
import com.stridelikeaboss.core.designsystem.component.Verdict
import com.stridelikeaboss.core.designsystem.component.VerdictSection
import com.stridelikeaboss.core.designsystem.component.VerdictState
import java.time.Duration
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class NowCardsTest {
    @Test
    fun `a review card shows its agent, verdicts and first failed note`() {
        val card = NowCard.of(NowDecisions.review, NOW)

        assertEquals(DecisionKind.Review, card.kind)
        assertEquals(AgentAvatarContent("Claude"), card.content.agent)
        assertEquals(Priority.fromApi("critical"), card.content.priority)
        assertEquals(3, card.content.holdsUp)
        assertEquals(Duration.ofMinutes(2), card.content.waited)
        assertEquals(
            listOf(
                Verdict(VerdictSection.AcceptanceCriteria, VerdictState.Passed),
                Verdict(VerdictSection.TestingStrategy, VerdictState.Passed),
                Verdict(VerdictSection.Patterns, VerdictState.Failed),
                Verdict(VerdictSection.SecurityConsiderations, VerdictState.Passed)
            ),
            card.content.verdicts
        )
        assertEquals("The member query sits in the LiveView, not the Organizations context.", card.content.issue)
    }

    @Test
    fun `a verdict the reviewer did not give reads as not assessed`() {
        val review = NowDecisions.review.copy(
            detail = DecisionDetail.Review(
                verdicts = listOf(
                    com.stridelikeaboss.core.data.DecisionVerdict(
                        com.stridelikeaboss.core.data.DecisionSection.PATTERNS,
                        null
                    )
                ),
                firstFailedNote = null
            )
        )

        assertEquals(
            listOf(Verdict(VerdictSection.Patterns, VerdictState.NotAssessed)),
            NowCard.of(review, NOW).content.verdicts
        )
    }

    @Test
    fun `only a review card names its agent on its own row`() {
        assertNull(NowCard.of(NowDecisions.claimExpired, NOW).content.agent)
        assertNull(NowCard.of(NowDecisions.released, NOW).content.agent)
    }

    @Test
    fun `a null holds_up shows no holds-up count`() {
        val card = NowCard.of(NowDecisions.review.copy(holdsUp = null), NOW)

        assertEquals(0, card.content.holdsUp)
    }

    @Test
    fun `a decision with no since shows no age`() {
        assertNull(NowCard.of(NowDecisions.review.copy(since = null), NOW).content.waited)
    }

    @Test
    fun `a claim_expired card says who held it and for how many minutes`() {
        val card = NowCard.of(NowDecisions.claimExpired, NOW)

        assertEquals(NowCardDetail.ClaimExpired(ClaimHolder("Codex", 60)), card.detail)
    }

    @Test
    fun `a claim held 89 seconds rounds to one minute and 90 seconds to two`() {
        val claimedAt = NOW.minus(Duration.ofHours(1))

        fun held(seconds: Long): NowCardDetail = NowCard.of(
            NowDecisions.claimExpired.copy(
                detail = DecisionDetail.ClaimExpired(claimedAt, claimedAt.plusSeconds(seconds))
            ),
            NOW
        ).detail

        assertEquals(NowCardDetail.ClaimExpired(ClaimHolder("Codex", 1)), held(89))
        assertEquals(NowCardDetail.ClaimExpired(ClaimHolder("Codex", 2)), held(90))
    }

    @Test
    fun `a claim_expired card with no agent says the claim ran out`() {
        val card = NowCard.of(NowDecisions.claimExpired.copy(agent = null), NOW)

        assertEquals(NowCardDetail.ClaimExpired(holder = null), card.detail)
        assertEquals(listOf(NowAction.MOVE_TO_BACKLOG, NowAction.OPEN_ON_WEB), card.buttons)
    }

    @Test
    fun `a claim that expired before it was claimed names no minutes`() {
        val backwards = DecisionDetail.ClaimExpired(claimedAt = NOW, expiredAt = NOW.minusSeconds(60))

        assertEquals(
            NowCardDetail.ClaimExpired(holder = null),
            NowCard.of(NowDecisions.claimExpired.copy(detail = backwards), NOW).detail
        )
    }

    @Test
    fun `a claim with no claim time names no minutes`() {
        val missing = DecisionDetail.ClaimExpired(claimedAt = null, expiredAt = NOW)

        assertEquals(
            NowCardDetail.ClaimExpired(holder = null),
            NowCard.of(NowDecisions.claimExpired.copy(detail = missing), NOW).detail
        )
    }

    @Test
    fun `a failed hook carries its exit code and duration`() {
        val card = NowCard.of(NowDecisions.hookFailed, NOW)

        assertEquals(NowCardDetail.HookFailed(HookExit("1", Duration.ofSeconds(48))), card.detail)
    }

    @Test
    fun `a failed hook with no exit code names neither`() {
        val card = NowCard.of(
            NowDecisions.hookFailed.copy(detail = DecisionDetail.HookFailed(null, Duration.ofSeconds(48))),
            NOW
        )

        assertEquals(NowCardDetail.HookFailed(exit = null), card.detail)
    }

    @Test
    fun `a failed hook with no duration names neither`() {
        val card = NowCard.of(NowDecisions.hookFailed.copy(detail = DecisionDetail.HookFailed(2, null)), NOW)

        assertEquals(NowCardDetail.HookFailed(exit = null), card.detail)
    }

    @Test
    fun `a released card quotes the agent's reason after its avatar`() {
        assertEquals(
            NowCardDetail.Released(
                "Needs a decision: USD everywhere, or each board's own currency?",
                AgentAvatarContent("Codex")
            ),
            NowCard.of(NowDecisions.released, NOW).detail
        )
    }

    @Test
    fun `the agent's name in a sentence is stressed`() {
        val shown = emphasise("Codex held it for 60 minutes.", "Codex", STRESS)

        assertEquals(listOf(AnnotatedString.Range(STRESS, 0, 5)), shown.spanStyles)
    }

    @Test
    fun `a sentence that leaves out the agent's name stresses nothing`() {
        // A translation may leave the name out; a failure here is the test failing, not an error.
        val shown = runCatching { emphasise("The claim ran out.", "Codex", STRESS) }.getOrNull()

        assertEquals(emptyList<AnnotatedString.Range<SpanStyle>>(), shown?.spanStyles)
    }

    @Test
    fun `a Ready card has no task and opens its board`() {
        val card = NowCard.of(NowDecisions.readyEmpty, NOW)

        assertEquals(NowCardDetail.ReadyEmpty("Sales", idleAgents = 1, backlogCount = 5), card.detail)
        assertEquals(emptyList<NowAction>(), card.buttons)
        assertEquals(NowDestination.Backlog(12), card.board)
    }

    @Test
    fun `approve and request changes never become buttons`() {
        val card = NowCard.of(
            NowDecisions.review.copy(actions = listOf(DecisionAction.APPROVE, DecisionAction.REQUEST_CHANGES)),
            NOW
        )

        assertEquals(emptyList<NowAction>(), card.buttons)
    }

    @Test
    fun `buttons keep the server's order`() {
        val card = NowCard.of(
            NowDecisions.claimExpired.copy(
                actions = listOf(DecisionAction.OPEN_ON_WEB, DecisionAction.MOVE_TO_BACKLOG)
            ),
            NOW
        )

        assertEquals(listOf(NowAction.OPEN_ON_WEB, NowAction.MOVE_TO_BACKLOG), card.buttons)
    }

    @Test
    fun `a card shows only the buttons its kind offers`() {
        val card = NowCard.of(
            NowDecisions.released.copy(actions = listOf(DecisionAction.OPEN_REVIEW, DecisionAction.REPLY)),
            NOW
        )

        assertEquals(listOf(NowAction.REPLY), card.buttons)
    }

    @Test
    fun `Open on the web shows only when the server names a Stride page`() {
        val card = NowCard.of(NowDecisions.review.copy(webUrl = null), NOW)

        assertEquals(listOf(NowAction.OPEN_REVIEW), card.buttons)
    }

    @Test
    fun `a task's buttons wait for a task`() {
        val card = NowCard.of(NowDecisions.review.copy(taskId = null), NOW)

        assertEquals(listOf(NowAction.OPEN_ON_WEB), card.buttons)
    }

    @Test
    fun `Open review goes to the task's review`() {
        assertEquals(
            NowDestination.Review(2701),
            NowCard.of(NowDecisions.review, NOW).destination(NowAction.OPEN_REVIEW)
        )
    }

    @Test
    fun `Open on the web goes to the server's page`() {
        assertEquals(
            NowDestination.Web("https://www.stridelikeaboss.com/boards/7/tasks/2701"),
            NowCard.of(NowDecisions.review, NOW).destination(NowAction.OPEN_ON_WEB)
        )
    }

    @Test
    fun `reply, move and the attempt stay on Now until their task builds them`() {
        val released = NowCard.of(NowDecisions.released, NOW)

        assertNull(released.destination(NowAction.REPLY))
        assertNull(released.destination(NowAction.MOVE_TO_BACKLOG))
        assertNull(NowCard.of(NowDecisions.hookFailed, NOW).destination(NowAction.VIEW_ATTEMPT))
    }

    private companion object {
        val STRESS = SpanStyle(fontWeight = FontWeight.Bold)
    }
}
