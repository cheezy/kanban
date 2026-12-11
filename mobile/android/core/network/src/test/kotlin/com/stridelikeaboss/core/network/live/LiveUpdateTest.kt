package com.stridelikeaboss.core.network.live

import com.stridelikeaboss.core.network.fixtures.SharedFixtures
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class LiveUpdateTest {
    private val decisions = SharedFixtures.body("listMyDecisions")
    private val agents = SharedFixtures.body("listMyAgents")

    @Test
    fun `me inbox's push reads as the body of the decisions route`() {
        val pushed = (LiveTopic.INBOX.decode(decisions) as LiveUpdate.Decisions).decisions

        assertEquals(
            listOf("review-4812", "released-9001", "claim_expired-4814", "hook_failed-4815", "ready_empty-12"),
            pushed.items.map { it.id }
        )
    }

    @Test
    fun `me agents' push reads as the body of the agents route`() {
        val pushed = (LiveTopic.AGENTS.decode(agents) as LiveUpdate.Agents).agents

        assertEquals(listOf("Claude Opus 4.6", "Codex"), pushed.agents.map { it.name })
        assertEquals(listOf("G88"), pushed.goals.map { it.identifier })
    }

    @Test
    fun `a push of the wrong shape reads as nothing`() {
        assertNull(succeeds { LiveTopic.INBOX.decode(agents) })
    }

    @Test
    fun `a push that is not JSON reads as nothing`() {
        assertNull(succeeds { LiveTopic.AGENTS.decode("not json") })
    }

    @Test
    fun `a push with a date that has no offset reads as nothing`() {
        val local = agents.replace(Regex("""("last_active_at":\s*")([^"]+?)Z"""), "$1$2")

        assertNull(succeeds { LiveTopic.AGENTS.decode(local) })
    }

    @Test
    fun `each topic names the channel and event the server uses`() {
        assertEquals("me:inbox" to "decisions", LiveTopic.INBOX.topic to LiveTopic.INBOX.event)
        assertEquals("me:agents" to "agents", LiveTopic.AGENTS.topic to LiveTopic.AGENTS.event)
    }

    /** Runs [call], failing the test, not erroring it, when it throws. */
    private inline fun <T> succeeds(call: () -> T): T = try {
        call()
    } catch (thrown: RuntimeException) {
        throw AssertionError("It threw $thrown", thrown)
    }
}
