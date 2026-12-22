package com.stridelikeaboss.feature.agents

import androidx.annotation.StringRes
import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.data.GoalFilterCounts
import com.stridelikeaboss.core.data.GoalsFilter
import com.stridelikeaboss.core.designsystem.R as DesignR
import java.time.Instant

/**
 * What the Goals side of the Agents tab shows: the chosen filter's own list,
 * and how many goals each filter matches. The side is offline while the
 * network is down or the chosen filter's last request failed.
 */
@Immutable
internal data class GoalsUiState(
    val filter: GoalsFilter = GoalsFilter.OPEN,
    val lists: Map<GoalsFilter, GoalsFilterList> = emptyMap(),
    /** The counts the newest answer of any filter carried, or null before one. */
    val counts: GoalFilterCounts? = null,
    val online: Boolean = true,
    /** A pull to refresh is asking again. */
    val refreshing: Boolean = false
) {
    /** The chosen filter's list, empty before its first answer. */
    val list: GoalsFilterList get() = list(filter)

    val rows: List<ListedGoalContent> get() = list.rows

    val isOffline: Boolean get() = !online || list.lastLoadFailed

    /** The fetch time the offline banner names, or null when the side is online or shows nothing fetched. */
    val offlineSince: Instant? get() = list.fetchedAt.takeIf { isOffline }

    val content: GoalsContent
        get() = when {
            rows.isNotEmpty() -> GoalsContent.LIST
            !list.hasAnswer -> if (isOffline) GoalsContent.NOTHING_SAVED else GoalsContent.LOADING
            else -> GoalsContent.EMPTY
        }

    /** The filter has another page. */
    val showsMore: Boolean get() = list.nextPage != null

    val canShowMore: Boolean get() = showsMore && !list.loadingMore

    /** The count the switch's Goals chip shows, once an answer carried it. */
    val openCount: Int? get() = counts?.open

    val chips: List<GoalsFilterChip>
        get() = GoalsFilter.entries.map { chip ->
            val count = when (chip) {
                GoalsFilter.OPEN -> counts?.open
                GoalsFilter.DONE -> counts?.done
                GoalsFilter.NO_TARGET -> counts?.noTarget
            }
            GoalsFilterChip(chip, chip == filter, count)
        }

    fun list(of: GoalsFilter): GoalsFilterList = lists[of] ?: GoalsFilterList()

    /** This state with [change] made to one filter's list, the other filters' lists left as they are. */
    fun changing(of: GoalsFilter, change: (GoalsFilterList) -> GoalsFilterList): GoalsUiState =
        copy(lists = lists + (of to change(list(of))))
}

/** One filter's goals, page 1 and the pages Show more added, newest first. */
@Immutable
internal data class GoalsFilterList(
    val rows: List<ListedGoalContent> = emptyList(),
    /** The server's count of the filter's goals when page 1 was read. */
    val total: Int = 0,
    val nextPage: Int? = null,
    val fetchedAt: Instant? = null,
    val hasAnswer: Boolean = false,
    val lastLoadFailed: Boolean = false,
    /** Show more is asking for the next page. */
    val loadingMore: Boolean = false
)

/** One chip of the filter bar: its filter, whether it is chosen, and how many goals it matches, once known. */
@Immutable
internal data class GoalsFilterChip(val filter: GoalsFilter, val selected: Boolean, val count: Int?) {
    @get:StringRes
    val label: Int
        get() = when (filter) {
            GoalsFilter.OPEN -> DesignR.string.goals_filter_open
            GoalsFilter.DONE -> DesignR.string.goal_done
            GoalsFilter.NO_TARGET -> DesignR.string.goals_no_target
        }
}

/** What fills the Goals side below its filter bar. */
internal enum class GoalsContent {
    /** The filter's first answer is on its way. */
    LOADING,

    /** Offline, with nothing of this filter saved on the device to show. */
    NOTHING_SAVED,

    /** No goal matches the filter. */
    EMPTY,
    LIST
}
