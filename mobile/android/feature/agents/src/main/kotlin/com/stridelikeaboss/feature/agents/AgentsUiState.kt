package com.stridelikeaboss.feature.agents

import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.data.AgentGoal
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.GoalContent
import com.stridelikeaboss.core.designsystem.component.ProgressCounts
import java.time.Instant

/**
 * What the Agents tab shows: the side the switch chose and, on the Agents
 * side, the agents with their pills and the open goals they work on. The
 * screen is offline while the network is down or the last request failed.
 */
@Immutable
internal data class AgentsUiState(
    val side: AgentsSide = AgentsSide.AGENTS,
    val rows: List<AgentRowContent> = emptyList(),
    val goals: List<AgentGoalCard> = emptyList(),
    val fetchedAt: Instant? = null,
    val online: Boolean = true,
    val lastLoadFailed: Boolean = false,
    val hasAnswer: Boolean = false
) {
    val isOffline: Boolean get() = !online || lastLoadFailed

    /** The roster shown is the server's latest, which the channel keeps current. */
    val isLive: Boolean get() = hasAnswer && !isOffline

    /** The fetch time the offline banner names, or null when the screen is online or shows nothing fetched. */
    val offlineSince: Instant? get() = fetchedAt.takeIf { isOffline }

    val content: AgentsContent
        get() = when {
            rows.isNotEmpty() || goals.isNotEmpty() -> AgentsContent.ROSTER
            !hasAnswer -> if (isOffline) AgentsContent.NOTHING_SAVED else AgentsContent.LOADING
            else -> AgentsContent.EMPTY
        }

    /** The switch's chips; Goals counts the open goals once the roster answered, and Targets counts nothing yet. */
    val chips: List<AgentsSideChip>
        get() = AgentsSide.entries.map { chip ->
            val count = if (chip == AgentsSide.GOALS && hasAnswer) goals.size else null
            AgentsSideChip(chip, chip == side, count)
        }

    /** The sentence a side not built yet shows in place of its list, or null on the Agents side. */
    val laterText: AgentsText?
        get() = when (side) {
            AgentsSide.AGENTS -> null
            AgentsSide.TARGETS -> AgentsText(DesignR.string.agents_targets_later)
            AgentsSide.GOALS -> AgentsText(DesignR.string.agents_goals_later)
        }

    val showsWorkingNow: Boolean get() = rows.isNotEmpty()

    val showsGoals: Boolean get() = goals.isNotEmpty()

    /** "3 of 4 busy", beside the Working now heading. */
    val busySummary: AgentsText
        get() = AgentsText.plural(
            DesignR.plurals.agents_busy_count,
            rows.size,
            rows.count { row -> row.isBusy }.toString(),
            rows.size
        )

    /** "3 open", beside the Goals heading. */
    val goalsHeading: AgentsText get() = AgentsText.plural(DesignR.plurals.agents_goals_open, goals.size, goals.size)
}

/** What fills the Agents side below its switch. */
internal enum class AgentsContent {
    /** The first answer is on its way. */
    LOADING,

    /** Offline, with nothing saved on the device to show. */
    NOTHING_SAVED,

    /** No agent and no open goal. */
    EMPTY,
    ROSTER
}

/** One open goal the agents work on, as the goals section draws it, and the id it opens. */
@Immutable
internal data class AgentGoalCard(val id: Int, val content: GoalContent) {
    companion object {
        /** The waiting-on-you count is the goal's tasks in Review, as the iOS app counts it. */
        fun of(goal: AgentGoal): AgentGoalCard {
            val counts = goal.counts
            val progress = ProgressCounts(
                total = counts.total,
                done = counts.completed,
                review = counts.review,
                doing = counts.doing,
                blocked = counts.blocked
            )
            return AgentGoalCard(
                id = goal.id,
                content = GoalContent(
                    identifier = goal.identifier,
                    title = goal.title,
                    progress = progress,
                    waitingOnYou = counts.review,
                    hookFailed = goal.hookFailed
                )
            )
        }
    }
}
