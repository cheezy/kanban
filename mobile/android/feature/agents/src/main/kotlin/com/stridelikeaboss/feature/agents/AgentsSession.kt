package com.stridelikeaboss.feature.agents

/**
 * What the shell tells Agents: [start] when the shell shows, signed in, or
 * comes back to the front, and [forget] at a sign-out, so a late answer of the
 * person before never shows.
 */
public interface AgentsSession {
    public fun start()

    public fun forget()
}

/** What the Agents screen asks the shell to do once. */
internal sealed interface AgentsEffect {
    /** Open the goal with [goalId]. */
    data class OpenGoal(val goalId: Int) : AgentsEffect
}

/** The Agents tab's sessions as the one session the shell tells, passed on in the order given. */
public class AgentsSessions(private vararg val sessions: AgentsSession) : AgentsSession {
    override fun start() {
        sessions.forEach(AgentsSession::start)
    }

    override fun forget() {
        sessions.forEach(AgentsSession::forget)
    }
}
