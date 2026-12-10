package com.stridelikeaboss.app

import androidx.annotation.DrawableRes
import androidx.annotation.StringRes
import com.stridelikeaboss.core.designsystem.R as DesignR

/** The navigation bar's four destinations, in its order. */
internal enum class Destination(@param:StringRes val label: Int, @param:DrawableRes val icon: Int) {
    NOW(DesignR.string.tab_now, R.drawable.ic_nav_now),
    REVIEW(DesignR.string.tab_review, R.drawable.ic_nav_review),
    BOARDS(DesignR.string.tab_boards, R.drawable.ic_nav_boards),
    AGENTS(DesignR.string.tab_agents, R.drawable.ic_nav_agents)
}
