package com.stridelikeaboss.feature.now

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class NowUiStateTest {
    private val cards = NowUiState(
        cards = NowDecisions.all.map { decision -> NowCard.of(decision, NOW) },
        counts = NowDecisions.counts,
        hasAnswer = true
    )
    private val reviewsOnly = cards.copy(cards = listOf(NowCard.of(NowDecisions.review, NOW)))

    @Test
    fun `a chosen filter with cards in it stays selected`() {
        assertEquals(NowFilter.PROBLEMS, cards.copy(filter = NowFilter.PROBLEMS).selectedFilter)
    }

    @Test
    fun `a chosen filter left with no card shows All selected and every card`() {
        val state = reviewsOnly.copy(filter = NowFilter.READY)

        assertEquals(NowFilter.ALL, state.selectedFilter)
        assertEquals(listOf("review-2701"), state.visibleCards.map { card -> card.id })
    }

    @Test
    fun `the chosen filter's chip is the selected one`() {
        val state = cards.copy(filter = NowFilter.PROBLEMS)

        assertTrue(state.isSelected(NowFilter.PROBLEMS))
        assertFalse(state.isSelected(NowFilter.ALL))
    }

    @Test
    fun `a chosen filter left with no card has All's chip selected`() {
        assertTrue(reviewsOnly.copy(filter = NowFilter.READY).isSelected(NowFilter.ALL))
    }

    @Test
    fun `a chip with cards in it can be chosen`() {
        assertTrue(reviewsOnly.canSelect(NowFilter.REVIEWS))
    }

    @Test
    fun `a chip with no card in it cannot be chosen`() {
        assertFalse(reviewsOnly.canSelect(NowFilter.PROBLEMS))
    }

    @Test
    fun `All can be chosen with no card at all`() {
        assertTrue(NowUiState(hasAnswer = true).canSelect(NowFilter.ALL))
    }

    @Test
    fun `the summary names what is held up when something is`() {
        assertTrue(cards.showsHeldUp)
    }

    @Test
    fun `the summary leaves held up out when nothing is`() {
        assertFalse(cards.copy(counts = NowDecisions.counts.copy(heldUp = 0)).showsHeldUp)
    }

    @Test
    fun `the header names the working agents when one is working`() {
        assertTrue(cards.showsAgentsWorking)
    }

    @Test
    fun `the header leaves the agents out when none is working`() {
        assertFalse(cards.copy(counts = NowDecisions.counts.copy(agentsWorking = 0)).showsAgentsWorking)
    }
}
