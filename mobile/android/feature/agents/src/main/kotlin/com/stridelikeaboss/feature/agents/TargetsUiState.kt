package com.stridelikeaboss.feature.agents

import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.TargetStatus
import java.time.Instant

/**
 * What the Targets side of the Agents tab shows: one row per target in the
 * server's order, soonest target date first, and a count of them in each
 * status. The side is offline while the network is down or the last request
 * failed.
 */
@Immutable
internal data class TargetsUiState(
    val rows: List<TargetRowContent> = emptyList(),
    val fetchedAt: Instant? = null,
    val online: Boolean = true,
    val lastLoadFailed: Boolean = false,
    val hasAnswer: Boolean = false,
    /** A pull to refresh is asking again. */
    val refreshing: Boolean = false
) {
    val isOffline: Boolean get() = !online || lastLoadFailed

    /** The fetch time the offline banner names, or null when the side is online or shows nothing fetched. */
    val offlineSince: Instant? get() = fetchedAt.takeIf { isOffline }

    val content: TargetsContent
        get() = when {
            rows.isNotEmpty() -> TargetsContent.LIST
            !hasAnswer -> if (isOffline) TargetsContent.NOTHING_SAVED else TargetsContent.LOADING
            else -> TargetsContent.EMPTY
        }

    /** The count the switch's Targets chip shows, once the list is known. */
    val count: Int? get() = rows.size.takeIf { hasAnswer }

    /** "1 at risk", beside the Targets heading. */
    val heading: AgentsText
        get() {
            val atRisk = rows.count { row -> row.status == TargetStatus.AtRisk }
            return AgentsText.plural(DesignR.plurals.targets_at_risk, atRisk, atRisk)
        }

    /** How many targets stand in each status, in the tiles' order; a status this version does not know is in none. */
    val tiles: List<TargetTile>
        get() = TargetStatus.entries.map { status -> TargetTile(status, rows.count { row -> row.status == status }) }

    /**
     * The tiles as the header lays them out over [width] dp: all in one row,
     * two to a row in a column under [TILE_PAIR_WIDTH], or one to a row from
     * [TILE_STACK_SCALE].
     */
    fun tileRows(fontScale: Float, width: Float): List<List<TargetTile>> = when {
        fontScale >= TILE_STACK_SCALE -> tiles.map(::listOf)
        width < TILE_PAIR_WIDTH -> tiles.chunked(2)
        else -> listOf(tiles)
    }

    private companion object {
        /** From the design's extra-large text the labels outgrow a quarter of the row, as German's do. */
        const val TILE_STACK_SCALE = 1.5f

        /** Just under a 360 dp phone's list, less its padding: beside a detail the list is narrower and the labels break. */
        const val TILE_PAIR_WIDTH = 320f
    }
}

/** One status tile: the status and how many targets stand at it. */
@Immutable
internal data class TargetTile(val status: TargetStatus, val count: Int)

/** What fills the Targets side below the switch. */
internal enum class TargetsContent {
    /** The first answer is on its way. */
    LOADING,

    /** Offline, with nothing saved on the device to show. */
    NOTHING_SAVED,

    /** The person has no target. */
    EMPTY,
    LIST
}
