package com.stridelikeaboss.feature.agents

import org.junit.Assert.assertEquals
import org.junit.Test

class AgentsSessionsTest {
    private val calls = mutableListOf<String>()

    private fun session(name: String) = object : AgentsSession {
        override fun start() {
            calls += "start $name"
        }

        override fun forget() {
            calls += "forget $name"
        }
    }

    @Test
    fun `start reaches every session in the order given`() {
        AgentsSessions(session("agents"), session("targets")).start()

        assertEquals(listOf("start agents", "start targets"), calls)
    }

    @Test
    fun `forget reaches every session in the order given`() {
        AgentsSessions(session("agents"), session("targets")).forget()

        assertEquals(listOf("forget agents", "forget targets"), calls)
    }
}
