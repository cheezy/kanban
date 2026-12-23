package com.stridelikeaboss.core.designsystem.testing

import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.junit4.ComposeTestRule

/** Refreshes a list as TalkBack does, through the action named [label] rather than a pull. */
public fun ComposeTestRule.reloadWithTalkBack(label: String) {
    val list: SemanticsNodeInteraction = onNode(hasCustomAction(label))
    val reload = list.fetchSemanticsNode().config[SemanticsActions.CustomActions].single { it.label == label }
    runOnIdle { reload.action() }
    waitForIdle()
}

/** A node with an action of its own named [label] in TalkBack's menu. */
public fun hasCustomAction(label: String): SemanticsMatcher = SemanticsMatcher("has the custom action $label") { node ->
    node.config.getOrNull(SemanticsActions.CustomActions).orEmpty().any { action -> action.label == label }
}
