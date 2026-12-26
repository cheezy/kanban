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

        override fun selectAgents() {
            calls += "agents $name"
        }

        override fun selectGoals() {
            calls += "goals $name"
        }

        override fun selectTargets() {
            calls += "targets $name"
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

    @Test
    fun `a route to the agents reaches every session`() {
        AgentsSessions(session("agents"), session("targets")).selectAgents()

        assertEquals(listOf("agents agents", "agents targets"), calls)
    }

    @Test
    fun `a route to Goals reaches every session`() {
        AgentsSessions(session("agents"), session("targets")).selectGoals()

        assertEquals(listOf("goals agents", "goals targets"), calls)
    }

    @Test
    fun `a route to Targets reaches every session`() {
        AgentsSessions(session("agents"), session("targets")).selectTargets()

        assertEquals(listOf("targets agents", "targets targets"), calls)
    }
}
