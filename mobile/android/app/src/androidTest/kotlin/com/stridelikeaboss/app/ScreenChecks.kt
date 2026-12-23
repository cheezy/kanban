package com.stridelikeaboss.app

import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.isRoot
import androidx.compose.ui.test.junit4.ComposeTestRule
import androidx.compose.ui.test.junit4.accessibility.disableAccessibilityChecks
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.tryPerformAccessibilityChecks
import androidx.compose.ui.unit.dp
import com.google.android.apps.common.testing.accessibility.framework.AccessibilityCheckResult.AccessibilityCheckResultType
import com.google.android.apps.common.testing.accessibility.framework.AccessibilityViewCheckResult
import com.google.android.apps.common.testing.accessibility.framework.checks.SpeakableTextPresentCheck
import com.google.android.apps.common.testing.accessibility.framework.checks.TouchTargetSizeCheck
import com.google.android.apps.common.testing.accessibility.framework.integrations.espresso.AccessibilityValidator
import com.google.android.apps.common.testing.accessibility.framework.uielement.ViewHierarchyElement
import com.stridelikeaboss.core.designsystem.testing.brokenWords
import com.stridelikeaboss.core.designsystem.testing.cutTexts

/**
 * Runs the Accessibility Test Framework over what is on the screen, looks for
 * cut texts and broken words, and keeps what they find instead of stopping at
 * the first, each finding once.
 */
internal class ScreenChecks(private val compose: ComposeTestRule, private val settings: AuditSettings) {
    private val found = sortedMapOf<String, AuditedScreen>()
    private var screen = AuditedScreen.SIGN_IN
    private var hasScrolled = false
    private var sidewaysRows = emptySet<String>()
    private var pagers = emptySet<String>()

    private val validator = AccessibilityValidator()
        .setRunChecksFromRootView(true)
        .setThrowExceptionFor(null)
        .addCheckListener { _, results: List<AccessibilityViewCheckResult> ->
            keep(results.filter { result -> result.isFailure() }.map { result -> result.reading() })
        }

    val findings: List<String>
        get() = found.map { (finding, screen) -> "$screen: $finding" }

    /** Checks every window, a sheet's or a menu's too. The checks are on only here, not while a walk scrolls or taps. */
    fun run(checked: AuditedScreen, afterScrolling: Boolean) {
        screen = checked
        hasScrolled = afterScrolling
        sidewaysRows = tagsOf(SIDEWAYS_ROW)
        pagers = tagsOf(PAGER)
        compose.enableAccessibilityChecks(validator)
        compose.onAllNodes(isRoot()).tryPerformAccessibilityChecks()
        compose.disableAccessibilityChecks()
        keep(compose.cutTexts().map { text -> "cuts off \"$text\"" })
        if (settings.language == AuditSettings.GERMAN_LARGEST.language) {
            keep(compose.brokenWords().map { word -> "breaks a word with no hyphen: $word" })
        }
    }

    private fun keep(findings: List<String>) {
        for (finding in findings) found.putIfAbsent(finding, screen)
    }

    /**
     * An error or a small target the framework passed over, but for the
     * exceptions docs/android-accessibility.md records with their reasons.
     */
    private fun AccessibilityViewCheckResult.isFailure(): Boolean {
        val view = element
        val excused = view != null && when (accessibilityHierarchyCheck) {
            TouchTargetSizeCheck::class.java ->
                view.isCutByItsList() || view.isBesideAScrolledList() || view.isOnMaterialsClock()

            SpeakableTextPresentCheck::class.java -> view.isCutByItsList()

            else -> false
        }
        return (type == AccessibilityCheckResultType.ERROR || isPassedOver()) && !excused
    }

    /** The framework runs no size check on a target that touches any edge of what scrolls, so the audit measures it. */
    private fun AccessibilityViewCheckResult.isPassedOver(): Boolean {
        val view = element
        return accessibilityHierarchyCheck == TouchTargetSizeCheck::class.java &&
            type == AccessibilityCheckResultType.NOT_RUN && view != null &&
            view.isClickable == true && view.isVisibleToUser == true && view.isSmall()
    }

    private fun ViewHierarchyElement.isSmall(): Boolean {
        val least = with(compose.density) { TARGET.toPx() }.toInt()
        return boundsInScreen.width < least || boundsInScreen.height < least
    }

    /**
     * Material's clock face sizes its own AM and PM and its rings of hours, and
     * takes no size from the app. They have no tag or name; the app's buttons do.
     */
    private fun ViewHierarchyElement.isOnMaterialsClock(): Boolean = screen == AuditedScreen.QUIET_HOURS &&
        testTag == null && accessibilityClassName == "android.view.View"

    private fun AccessibilityViewCheckResult.reading(): String {
        val view = element
        val name = view?.testTag ?: view?.contentDescription ?: view?.text ?: view?.accessibilityClassName
        return "${accessibilityHierarchyCheck.simpleName} on $name ${view?.boundsInScreen}: $message"
    }

    /**
     * Whether the edge of a list that scrolls on cuts the item: the part left
     * is no measure of its target and may have lost its label, and the page
     * before or after shows it whole.
     */
    private fun ViewHierarchyElement.isCutByItsList(): Boolean = hasParent { parent -> parent.cuts(this) }

    /**
     * Whether the control stands outside the lists after they scrolled: the
     * 48 dp touch area of a row cut at a list's edge then lies over it, and the
     * page before the scroll measured it whole.
     */
    private fun ViewHierarchyElement.isBesideAScrolledList(): Boolean = hasScrolled &&
        !hasParent { parent -> parent.canScrollForward() == true || parent.canScrollBackward() == true }

    private fun ViewHierarchyElement.hasParent(matches: (ViewHierarchyElement) -> Boolean): Boolean {
        var parent: ViewHierarchyElement? = parentView
        while (parent != null && !matches(parent)) parent = parent.parentView
        return parent != null
    }

    /** A list cuts at its foot and its top, a row that scrolls sideways at its ends, and a pager shows whole pages. */
    private fun ViewHierarchyElement.cuts(item: ViewHierarchyElement): Boolean {
        val list = boundsInScreen
        val part = item.boundsInScreen
        val goesOn = canScrollForward() == true
        val goesBack = canScrollBackward() == true
        return when (testTag) {
            in pagers -> false
            in sidewaysRows -> (goesOn && part.right >= list.right) || (goesBack && part.left <= list.left)
            else -> (goesOn && part.bottom >= list.bottom) || (goesBack && part.top <= list.top)
        }
    }

    /** The framework gives no direction, so Compose names what scrolls sideways; one with no tag fails here. */
    private fun tagsOf(nodes: SemanticsMatcher): Set<String> =
        compose.onAllNodes(nodes).fetchSemanticsNodes().mapTo(mutableSetOf()) { it.config[SemanticsProperties.TestTag] }
}

private val TARGET = 48.dp

/** A row that scrolls sideways, such as the board's chips. */
internal val SIDEWAYS_ROW = SemanticsMatcher("is a sideways row") { node -> node.goesSideways() && !node.turnsPages() }

private val PAGER = SemanticsMatcher("is a pager") { node -> node.goesSideways() && node.turnsPages() }

private fun SemanticsNode.goesSideways(): Boolean = config.contains(SemanticsProperties.HorizontalScrollAxisRange)

private fun SemanticsNode.turnsPages(): Boolean =
    config.contains(SemanticsActions.PageLeft) || config.contains(SemanticsActions.PageRight)
