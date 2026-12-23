package com.stridelikeaboss.app

import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.junit4.ComposeTestRule
import androidx.compose.ui.test.performScrollToNode

/**
 * Scrolls the review workspace to [node] where it stacks the file under the
 * spec, as on a foldable's inner display; beside each other, both are on screen.
 */
internal fun ComposeTestRule.scrollStackedReviewTo(node: SemanticsMatcher) {
    val stacked = hasTestTag(STACKED_TAG)
    if (onAllNodes(stacked).fetchSemanticsNodes().isNotEmpty()) onNode(stacked).performScrollToNode(node)
}

/** `ReviewWorkspaceTags.STACKED`, which `:feature:review` keeps to itself. */
private const val STACKED_TAG = "review-workspace-stacked"
