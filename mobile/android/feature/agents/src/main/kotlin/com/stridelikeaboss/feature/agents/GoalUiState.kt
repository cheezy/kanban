package com.stridelikeaboss.feature.agents

import androidx.compose.runtime.Immutable
import java.time.Instant

/** What the Goal screen shows of the goal [goalId]; it is offline while the network is down or the last request failed. */
@Immutable
internal data class GoalUiState(
    val goalId: Int? = null,
    val goal: GoalDetailContent? = null,
    val fetchedAt: Instant? = null,
    val online: Boolean = true,
    val lastLoadFailed: Boolean = false,
    /** The server answered 404: the goal is archived, gone or not the person's to see. */
    val gone: Boolean = false,
    /** A pull to refresh is asking again. */
    val refreshing: Boolean = false
) {
    /** The fetch time the offline banner names, or null when the screen is online or shows nothing fetched. */
    val offlineSince: Instant? get() = fetchedAt.takeIf { !online || lastLoadFailed }

    val content: GoalScreenContent
        get() = when {
            goal != null -> GoalScreenContent.GOAL
            gone -> GoalScreenContent.GONE
            lastLoadFailed -> GoalScreenContent.NOTHING_SAVED
            else -> GoalScreenContent.LOADING
        }

    /** Neither the goal nor a 404 shows yet, so a saved copy may. */
    val awaitsAnswer: Boolean get() = goal == null && !gone

    /** The top bar's title while the goal shows. */
    val title: GoalTitle?
        get() = if (goalId == null || goal == null) null else GoalTitle(goalId, goal.identifier)

    /** This state on the screen of [id]: a fresh one until the view model has opened it. */
    fun shownFor(id: Int): GoalUiState = if (goalId == id) this else GoalUiState(goalId = id)
}

/** What fills the Goal screen. */
internal enum class GoalScreenContent {
    /** The first answer is on its way. */
    LOADING,

    /** The request failed, with nothing saved on the device to show. */
    NOTHING_SAVED,

    /** This goal is gone, with Show Goals. */
    GONE,
    GOAL
}

/** What the Goal screen asks the shell to do once. */
internal sealed interface GoalEffect {
    /** Opens the read-only task. */
    data class OpenTask(val taskId: Int, val boardId: Int) : GoalEffect

    data class OpenReview(val taskId: Int) : GoalEffect

    data object ShowGoals : GoalEffect
}

/** The [identifier] that titles the top bar while the goal [goalId] is on top. */
@Immutable
public data class GoalTitle(val goalId: Int, val identifier: String)
