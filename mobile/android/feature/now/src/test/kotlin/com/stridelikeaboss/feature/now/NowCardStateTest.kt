package com.stridelikeaboss.feature.now

import com.stridelikeaboss.core.data.DecisionAction
import com.stridelikeaboss.core.designsystem.R as DesignR
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class NowCardStateTest {
    private val review = NowCard.of(NowDecisions.review, NOW)
    private val claimExpired = NowCard.of(NowDecisions.claimExpired, NOW)
    private val ready = NowCard.of(NowDecisions.readyEmpty, NOW)
    private val closedReady = NowCard.of(NowDecisions.readyEmpty.copy(actions = emptyList()), NOW)

    @Test
    fun `a Review card's buttons are full size`() {
        assertFalse(review.smallButtons)
    }

    @Test
    fun `a problem card's buttons are small`() {
        assertTrue(claimExpired.smallButtons)
    }

    @Test
    fun `online a Review card opens its review`() {
        assertTrue(review.opensReview(isOffline = false))
    }

    @Test
    fun `offline a Review card opens nothing`() {
        assertFalse(review.opensReview(isOffline = true))
    }

    @Test
    fun `a Review card with no Open review opens nothing`() {
        val card = NowCard.of(NowDecisions.review.copy(actions = listOf(DecisionAction.OPEN_ON_WEB)), NOW)

        assertFalse(card.opensReview(isOffline = false))
    }

    @Test
    fun `a problem card never opens a review`() {
        val card = NowCard.of(NowDecisions.claimExpired.copy(actions = listOf(DecisionAction.OPEN_REVIEW)), NOW)

        assertFalse(card.opensReview(isOffline = false))
    }

    @Test
    fun `online a Ready card the server offers opens its board`() {
        assertTrue(ready.opensBoard(isOffline = false))
    }

    @Test
    fun `offline a Ready card opens nothing`() {
        assertFalse(ready.opensBoard(isOffline = true))
    }

    @Test
    fun `a Ready card the server offers no way to open never opens`() {
        assertFalse(closedReady.opensBoard(isOffline = false))
    }

    @Test
    fun `a Ready card the server offers shows its chevron offline too`() {
        assertTrue(ready.showsChevron)
    }

    @Test
    fun `a Ready card the server offers no way to open shows no chevron`() {
        assertFalse(closedReady.showsChevron)
    }

    @Test
    fun `online a button with somewhere to go can be tapped`() {
        assertTrue(review.canTap(NowAction.OPEN_REVIEW, isOffline = false))
    }

    @Test
    fun `offline no button can be tapped`() {
        assertFalse(review.canTap(NowAction.OPEN_REVIEW, isOffline = true))
    }

    @Test
    fun `a Reply button can be tapped online, since Now sends the reply itself`() {
        val released = NowCard.of(NowDecisions.released, NOW)

        assertTrue(released.canTap(NowAction.REPLY, isOffline = false))
    }

    @Test
    fun `no button can be tapped while the card's move is on its way`() {
        val released = NowCard.of(NowDecisions.released, NOW)

        assertFalse(released.canTap(NowAction.REPLY, isOffline = false, moving = true))
    }

    @Test
    fun `a card the server allows a button shows its buttons`() {
        assertTrue(claimExpired.showsButtons)
    }

    @Test
    fun `a card the server allows no button shows none`() {
        assertFalse(NowCard.of(NowDecisions.claimExpired.copy(actions = emptyList()), NOW).showsButtons)
    }

    @Test
    fun `offline a card with buttons needs a connection`() {
        assertTrue(claimExpired.needsConnection(isOffline = true))
    }

    @Test
    fun `online no card needs a connection`() {
        assertFalse(claimExpired.needsConnection(isOffline = false))
    }

    @Test
    fun `offline a Ready card the server offers needs a connection`() {
        assertTrue(ready.needsConnection(isOffline = true))
    }

    @Test
    fun `offline a card with nothing to open needs no connection`() {
        assertFalse(closedReady.needsConnection(isOffline = true))
    }

    @Test
    fun `a released card quotes the agent's reason`() {
        val detail = NowCard.of(NowDecisions.released, NOW).detail as NowCardDetail.Released

        assertEquals(
            NowText(
                DesignR.string.now_released_reason,
                listOf("Needs a decision: USD everywhere, or each board's own currency?")
            ),
            detail.quote
        )
    }

    @Test
    fun `a released card with no reason shows no quote`() {
        assertNull(NowCardDetail.Released(reason = null, agent = null).quote)
    }

    @Test
    fun `a claim_expired sentence names the agent and its minutes and stresses the agent`() {
        assertEquals(
            NowText(
                DesignR.plurals.now_claim_expired_agent,
                listOf("Codex", 60),
                quantity = 60,
                emphasis = "Codex"
            ),
            NowCardDetail.ClaimExpired(ClaimHolder("Codex", 60)).sentence
        )
    }

    @Test
    fun `a claim_expired sentence with no holder says the claim ran out`() {
        assertEquals(NowText(DesignR.string.now_claim_expired), NowCardDetail.ClaimExpired(holder = null).sentence)
    }
}
