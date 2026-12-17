package com.stridelikeaboss.feature.agents

import androidx.annotation.StringRes
import com.stridelikeaboss.core.designsystem.R as DesignR
import java.text.NumberFormat
import java.util.Locale

/** The three sides the Agents switch shows, in the board's order. */
internal enum class AgentsSide(@param:StringRes val label: Int) {
    AGENTS(DesignR.string.agents_side_agents),
    TARGETS(DesignR.string.agents_side_targets),
    GOALS(DesignR.string.agents_side_goals)
}

/** One chip of the switch: its side, whether it is chosen, and the count beside its name, if any. */
internal data class AgentsSideChip(val side: AgentsSide, val selected: Boolean, val count: Int?)

/** How a chip lays out its label and count, and the count in the reader's digits. */
internal object SwitchLayout {
    /** From the design's extra-large text a chip puts its count under its label, as the Boards chips do. */
    private const val STACK_SCALE = 1.5f

    fun stacks(fontScale: Float): Boolean = fontScale >= STACK_SCALE

    fun count(count: Int, locale: Locale): String = NumberFormat.getIntegerInstance(locale).format(count)
}
