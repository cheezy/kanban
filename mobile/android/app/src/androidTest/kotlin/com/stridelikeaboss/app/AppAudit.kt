package com.stridelikeaboss.app

import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import androidx.activity.compose.setContent
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasScrollToNodeAction
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.ComposeTestRule
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.performScrollToIndex
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performSemanticsAction
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import com.stridelikeaboss.app.push.NotifyModule
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.app.update.UpdateRequiredScreen
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme
import java.util.Locale

/** Drives the app through a walk on the debug stub's fixtures and checks each screen it is told to audit. */
@OptIn(ExperimentalTestApi::class)
internal class AppAudit(private val compose: ComposeTestRule, private val settings: AuditSettings) : AutoCloseable {
    val audited = mutableSetOf<AuditedScreen>()

    private val checks = ScreenChecks(compose, settings)
    private val app = ApplicationProvider.getApplicationContext<Context>()
    private val context = app.createConfigurationContext(
        Configuration(app.resources.configuration).apply { setLocale(Locale.forLanguageTag(settings.language)) }
    )
    private var scenario: ActivityScenario<MainActivity>? = null

    val findings: List<String>
        get() = checks.findings

    /** Whether the open shell has the rail, as a tablet's does. */
    var hasRail = false
        private set

    fun launch(stub: String = "allow", notify: String? = null) {
        val launch = Intent(app, MainActivity::class.java)
            .putExtra(SignInViewModel.STUB_EXTRA, stub)
            .putExtra(NotifyModule.STUB_EXTRA, notify)
        scenario = ActivityScenario.launch<MainActivity>(launch).onActivity { activity ->
            check(settings.match(activity.resources.configuration)) { "The app does not show $settings" }
        }
        shows(text(DesignR.string.sign_in_action))
    }

    /** Signs in with the fixtures and waits for Now's decisions. */
    fun openShell() {
        launch()
        tap(text(DesignR.string.sign_in_action))
        val waiting = context.resources.getQuantityString(DesignR.plurals.goal_waiting_on_you, WAITING, WAITING)
        shows(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, waiting))
        hasRail = exists(hasTestTag(RAIL_TAG))
    }

    /** Update required takes the app's place, which only the server's 426 does in the app. */
    fun showUpdateRequired() {
        scenario?.onActivity { activity ->
            activity.setContent { StrideTheme { UpdateRequiredScreen(onOpenStore = {}) } }
        }
        shows(text(DesignR.string.update_required_action_play))
    }

    /** The system's back, whatever the top bar's arrow is called. */
    fun goBack() {
        scenario?.onActivity { activity -> activity.onBackPressedDispatcher.onBackPressed() }
        compose.waitForIdle()
    }

    fun text(id: Int): SemanticsMatcher = hasText(context.getString(id))

    fun described(id: Int, vararg values: Any): SemanticsMatcher = hasContentDescription(context.getString(id, *values))

    fun shows(node: SemanticsMatcher) {
        if (!exists(node)) scrollListsTo(node)
        compose.waitUntilAtLeastOneExists(node, WAIT_MILLIS)
    }

    /** Presses the first [control] as TalkBack does, wherever its page is scrolled to. */
    fun tap(control: SemanticsMatcher) {
        val button = control and hasClickAction()
        shows(button)
        compose.onAllNodes(button).onFirst().performSemanticsAction(SemanticsActions.OnClick)
        compose.waitForIdle()
    }

    /** Checks [screen] page by page and scrolls it back to its top; a list longer than that repeats its rows. */
    fun audit(screen: AuditedScreen) {
        compose.waitForIdle()
        var page = 0
        do checkAcross(screen, afterScrolling = page > 0) while (page++ < MAX_PAGES && scrollsOn())
        scrollToTop()
        audited += screen
    }

    /** Checks what the window shows, with its sideways rows at their start and then step by step to their end. */
    private fun checkAcross(screen: AuditedScreen, afterScrolling: Boolean) {
        var step = 0
        do checks.run(screen, afterScrolling) while (step++ < MAX_PAGES && scrollsAside())
        for (row in compose.onAllNodes(SIDEWAYS_ROW).fetchSemanticsNodes()) row.scrollBy(x = -row.scrolledAside())
        compose.waitForIdle()
    }

    override fun close() {
        scenario?.close()
    }

    private fun exists(node: SemanticsMatcher): Boolean = compose.onAllNodes(node).fetchSemanticsNodes().isNotEmpty()

    private fun scrollListsTo(node: SemanticsMatcher) {
        for (list in compose.onAllNodes(hasScrollToNodeAction()).fetchSemanticsNodes()) {
            try {
                compose.onNode(list.itself()).performScrollToNode(node)
                return
            } catch (_: AssertionError) {
                // Another list holds it, or it is still loading, which shows() waits for.
            }
        }
    }

    /** Scrolls what has more below down by most of its height, or returns false when nothing has. */
    private fun scrollsOn(): Boolean {
        val scrolling = compose.onAllNodes(MORE_BELOW).fetchSemanticsNodes()
        for (node in scrolling) node.scrollBy(y = node.size.height * PAGE)
        compose.waitForIdle()
        return scrolling.isNotEmpty()
    }

    /** Scrolls each sideways row with more beyond its end by a step, or returns false when none has. */
    private fun scrollsAside(): Boolean {
        val scrolling = compose.onAllNodes(SIDEWAYS_ROW).fetchSemanticsNodes().filter { row ->
            row.scrolledAside() < row.config[SemanticsProperties.HorizontalScrollAxisRange].maxValue()
        }
        for (row in scrolling) row.scrollBy(x = row.size.width * STEP)
        compose.waitForIdle()
        return scrolling.isNotEmpty()
    }

    private fun SemanticsNode.scrolledAside(): Float = config[SemanticsProperties.HorizontalScrollAxisRange].value()

    /** Goes no further than the top: what is left of a longer scroll drags the sheet around it down. */
    private fun scrollToTop() {
        for (node in compose.onAllNodes(SCROLLED_DOWN).fetchSemanticsNodes()) {
            if (node.config.contains(SemanticsActions.ScrollToIndex)) {
                compose.onNode(node.itself()).performScrollToIndex(0)
            } else {
                node.scrollBy(y = -node.config[SemanticsProperties.VerticalScrollAxisRange].value())
            }
        }
        compose.waitForIdle()
    }

    private fun SemanticsNode.scrollBy(x: Float = 0f, y: Float = 0f) {
        compose.onNode(itself()).performSemanticsAction(SemanticsActions.ScrollBy) { scroll -> scroll(x, y) }
    }

    private fun SemanticsNode.itself(): SemanticsMatcher = SemanticsMatcher("is node $id") { node -> node.id == id }

    private companion object {
        const val WAIT_MILLIS = 15_000L

        /** The decisions waiting in the stub's fixtures. */
        const val WAITING = 4
        const val MAX_PAGES = 12

        /** Less than a whole page, so a row the edge cuts is whole on the next one. */
        const val PAGE = 0.7f

        /** Short enough that a chip of two thirds of the row's width shows whole at some step. */
        const val STEP = 0.3f

        val MORE_BELOW = SemanticsMatcher("has more below") { node ->
            node.config.getOrNull(SemanticsProperties.VerticalScrollAxisRange)
                ?.let { range -> range.value() < range.maxValue() } == true
        }
        val SCROLLED_DOWN = SemanticsMatcher("is scrolled down") { node ->
            node.config.getOrNull(SemanticsProperties.VerticalScrollAxisRange)?.let { range -> range.value() > 0f } ==
                true
        }
    }
}
