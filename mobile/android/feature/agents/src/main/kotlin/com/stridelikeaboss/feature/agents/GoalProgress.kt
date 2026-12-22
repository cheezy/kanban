package com.stridelikeaboss.feature.agents

import com.stridelikeaboss.core.data.AgentGoalCounts
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.ProgressCounts

/** The server's counts as the progress bar takes them. */
internal fun AgentGoalCounts.toProgress(): ProgressCounts =
    ProgressCounts(total = total, done = completed, review = review, doing = doing, blocked = blocked)

/** "4/9". */
internal fun ProgressCounts.fraction(): AgentsText =
    AgentsText.plural(DesignR.plurals.goal_progress_fraction, total, done, total)
