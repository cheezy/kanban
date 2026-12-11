package com.stridelikeaboss.feature.now

import android.content.Context
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertHeightIsEqualTo
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.assertWidthIsEqualTo
import androidx.compose.ui.test.getBoundsInRoot
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.unit.dp
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme
import java.time.Duration
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h2600dp-xxhdpi")
class NowScreenTest {
    @get:Rule
    val compose = createComposeRule()

    private val context: Context = ApplicationProvider.getApplicationContext()
    private val actions = mutableListOf<Pair<String, NowAction>>()
    private val boards = mutableListOf<String>()
    private val filters = mutableListOf<NowFilter>()

    @Before
    fun checks() {
        compose.enableAccessibilityChecks()
    }

    @Test
    fun `the cards show in the server's order`() {
        show(CARDS)

        val titles = NowDecisions.all.mapNotNull { decision -> decision.title }
        val tops = titles.map { title -> compose.onNodeWithText(title).fetchSemanticsNode().boundsInRoot.top }
        assertEquals(tops.sorted(), tops)
    }

    @Test
    fun `tapping a Review card opens its review`() {
        show(CARDS)

        compose.onNodeWithText("Add seat count to org admin page", useUnmergedTree = true).performClick()

        assertEquals(listOf("review-2701" to NowAction.OPEN_REVIEW), actions)
    }

    @Test
    fun `each button with somewhere to go sends its own action`() {
        show(CARDS)

        compose.onNodeWithText(string(DesignR.string.now_open_review)).performClick()
        compose.onAllNodesWithText(string(DesignR.string.now_open_on_web))[1].performClick()

        assertEquals(
            listOf("review-2701" to NowAction.OPEN_REVIEW, "claim-2702" to NowAction.OPEN_ON_WEB),
            actions
        )
    }

    @Test
    fun `online View attempt can be tapped and names no connection`() {
        show(CARDS)

        compose.onNodeWithText(string(DesignR.string.now_view_attempt)).assertIsEnabled()
            .assert(SemanticsMatcher.keyNotDefined(SemanticsProperties.StateDescription))
    }

    @Test
    fun `no card offers approve or request changes`() {
        show(CARDS)

        compose.onAllNodes(hasText(string(DesignR.string.review_approve), substring = false)).assertCountEquals(0)
        compose.onAllNodes(hasText(string(DesignR.string.review_request_changes), substring = false))
            .assertCountEquals(0)
    }

    @Test
    fun `tapping a Ready card opens its board`() {
        show(CARDS)

        compose.onNodeWithText("1 agent idle. 5 tasks in Backlog to choose from.", useUnmergedTree = true)
            .performClick()

        assertEquals(listOf("ready-12"), boards)
    }

    @Test
    fun `a Ready card the server offers no way to open is not a button`() {
        val card = NowCard.of(NowDecisions.readyEmpty.copy(actions = emptyList()), NOW)
        show(CARDS.copy(cards = listOf(card)))

        compose.onNode(hasText("1 agent idle. 5 tasks in Backlog to choose from.", substring = true))
            .assert(SemanticsMatcher.keyNotDefined(SemanticsProperties.Role))
        compose.onAllNodes(hasClickAction() and hasText("Sales", substring = true)).assertCountEquals(0)
    }

    @Test
    fun `a filter chip selects its filter and says it is selected`() {
        show(CARDS)

        compose.onNodeWithText(string(DesignR.string.now_filter_problems), useUnmergedTree = true).performClick()

        assertEquals(listOf(NowFilter.PROBLEMS), filters)
        compose.onNode(hasText(string(DesignR.string.now_filter_all), substring = true) and hasClickAction())
            .assertIsSelected()
    }

    @Test
    fun `a filter chip with no card in it is disabled`() {
        show(CARDS.copy(cards = listOf(NowCard.of(NowDecisions.review, NOW))))

        compose.onNode(hasText(string(DesignR.string.now_filter_ready), substring = true) and hasClickAction())
            .assertIsNotEnabled()
        compose.onNode(hasText(string(DesignR.string.now_filter_reviews), substring = true) and hasClickAction())
            .assertIsEnabled()
    }

    @Test
    fun `a filter chip lays out at the board's 32 dp`() {
        show(CARDS)

        compose.onNode(hasText(string(DesignR.string.now_filter_all), substring = true) and hasClickAction())
            .assertHeightIsEqualTo(32.dp)
    }

    @Test
    @Config(qualifiers = "w1280dp-h800dp-xhdpi")
    fun `on a tablet the cards keep to the board's 640 dp column`() {
        show(CARDS)

        compose.onNodeWithTag(NowTags.LIST).assertWidthIsEqualTo(640.dp)
    }

    @Test
    fun `the order's heading is a heading`() {
        show(CARDS)

        compose.onNode(
            isHeading() and hasText(string(DesignR.string.now_sorted), ignoreCase = true)
        ).assertIsDisplayed()
    }

    @Test
    fun `a card's buttons wait while its move is on its way`() {
        show(CARDS.copy(moving = CARDS.cards.map { card -> card.id }.toSet()))

        compose.onNodeWithText(string(DesignR.string.now_view_attempt)).assertIsNotEnabled()
    }

    @Test
    fun `offline the buttons are disabled and say they need a connection`() {
        show(CARDS.copy(online = false, fetchedAt = NOW.minus(Duration.ofHours(2))))

        val needs = string(DesignR.string.now_needs_connection)
        compose.onAllNodesWithText(string(DesignR.string.now_open_on_web))[1].assertIsNotEnabled()
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, needs))
        compose.onNodeWithText("Add seat count to org admin page", useUnmergedTree = true).performClick()
        assertEquals(emptyList<Pair<String, NowAction>>(), actions)
    }

    @Test
    fun `TalkBack reads no footnote under offline buttons`() {
        show(CARDS.copy(online = false))

        compose.onAllNodes(hasText(string(DesignR.string.now_needs_connection))).assertCountEquals(0)
    }

    @Test
    fun `online a button with somewhere to go is enabled`() {
        show(CARDS)

        compose.onAllNodesWithText(string(DesignR.string.now_open_on_web))[1].assertIsEnabled()
    }

    @Test
    fun `a chosen filter left with no card shows All selected and the cards`() {
        show(CARDS.copy(cards = listOf(NowCard.of(NowDecisions.review, NOW)), filter = NowFilter.READY))

        compose.onNode(hasText(string(DesignR.string.now_filter_all), substring = true) and hasClickAction())
            .assertIsSelected()
        compose.onNodeWithText("Add seat count to org admin page").assertIsDisplayed()
    }

    @Test
    fun `the header's two parts share a line only with 12 dp or more between them`() {
        var width by mutableStateOf(411.dp)
        compose.setContent {
            StrideTheme { Box(Modifier.width(width)) { NowHeader(CARDS) } }
        }
        val counts = CARDS.counts
        val waiting = context.resources.getQuantityString(
            DesignR.plurals.goal_waiting_on_you,
            counts.waiting,
            counts.waiting
        )
        val working = context.resources.getQuantityString(
            DesignR.plurals.now_agents_working,
            counts.agentsWorking,
            counts.agentsWorking
        )

        val tooClose = (HEADER_WIDTHS step 3).filter { dp ->
            width = dp.dp
            compose.waitForIdle()
            val summary = compose.onNode(hasText(waiting, substring = true)).getBoundsInRoot()
            val agents = compose.onNode(hasText(working)).getBoundsInRoot()
            agents.top < summary.bottom && agents.left - summary.right < 12.dp
        }

        assertEquals(emptyList<Int>(), tooClose)
    }

    @Test
    fun `offline with cards shows the banner with the fetch time`() {
        show(CARDS.copy(online = false, fetchedAt = NOW.minus(Duration.ofHours(2))))

        compose.onNode(hasText("8:00", substring = true)).assertIsDisplayed()
    }

    @Test
    fun `loading shows the skeleton read as one label`() {
        show(NowUiState())

        compose.onNodeWithTag(NowTags.LOADING).assertIsDisplayed()
        compose.onNodeWithContentDescription(string(DesignR.string.now_loading)).assertIsDisplayed()
    }

    @Test
    fun `nothing waiting shows the empty state`() {
        show(NowUiState(hasAnswer = true))

        compose.onNodeWithTag(NowTags.EMPTY).assertIsDisplayed()
        compose.onNodeWithText(string(DesignR.string.now_empty)).assertIsDisplayed()
    }

    @Test
    fun `offline with nothing saved shows its own state`() {
        show(NowUiState(online = false))

        compose.onNodeWithTag(NowTags.NOTHING_SAVED).assertIsDisplayed()
        compose.onNodeWithText(string(DesignR.string.now_offline_nothing)).assertIsDisplayed()
    }

    @Test
    fun `a claim_expired card with no agent says the claim ran out`() {
        val card = NowCard.of(NowDecisions.claimExpired.copy(agent = null), NOW)
        show(CARDS.copy(cards = listOf(card)))

        compose.onNodeWithText(string(DesignR.string.now_claim_expired)).assertIsDisplayed()
    }

    @Test
    fun `a card with a null holds_up shows no holds-up pill`() {
        val card = NowCard.of(NowDecisions.review.copy(holdsUp = null), NOW)
        show(CARDS.copy(cards = listOf(card)))

        val pill = context.resources.getQuantityString(DesignR.plurals.decision_holds_up, HOLDS_UP, HOLDS_UP)
        compose.onAllNodes(hasText(pill, substring = true), useUnmergedTree = true).assertCountEquals(0)
        compose.onNodeWithText("Add seat count to org admin page", useUnmergedTree = true).assertIsDisplayed()
    }

    @Test
    fun `a card with holds_up shows its holds-up pill`() {
        show(CARDS.copy(cards = listOf(NowCard.of(NowDecisions.review, NOW))))

        val pill = context.resources.getQuantityString(DesignR.plurals.decision_holds_up, HOLDS_UP, HOLDS_UP)
        compose.onNodeWithText(pill, useUnmergedTree = true).assertIsDisplayed()
    }

    @Test
    fun `card text is shown as it comes and never as a link`() {
        val markup = NowDecisions.review.copy(
            title = "<a href=\"https://example.invalid\">[click](https://x.invalid)</a>"
        )
        show(CARDS.copy(cards = listOf(NowCard.of(markup, NOW))))

        compose.onNodeWithText("<a href=\"https://example.invalid\">[click](https://x.invalid)</a>").assertIsDisplayed()
        compose.onAllNodes(hasText("click", substring = true) and hasClickAction()).assertCountEquals(1)
    }

    @Test
    fun `a card that leaves the state leaves the screen`() {
        var state by mutableStateOf(CARDS)
        compose.setContent {
            StrideTheme {
                NowScreen(state, filters::add, { _, _ -> }, {}, {}, timeZone = UTC)
            }
        }

        state = CARDS.copy(cards = CARDS.cards.drop(1))

        compose.onAllNodesWithText("Add seat count to org admin page").assertCountEquals(0)
        compose.onNodeWithTag(NowTags.LIST).performScrollToNode(hasText("Audit log signing"))
        compose.onNodeWithText("Audit log signing").assertIsDisplayed()
    }

    private fun show(state: NowUiState) {
        compose.setContent {
            StrideTheme {
                NowScreen(
                    state = state,
                    onFilter = filters::add,
                    onAction = { card, action -> actions += card.id to action },
                    onOpenBoard = { card -> boards += card.id },
                    onCloseNotice = {},
                    timeZone = UTC
                )
            }
        }
    }

    private fun string(id: Int): String = context.getString(id)

    private companion object {
        const val HOLDS_UP = 3
        val HEADER_WIDTHS = 160..411
        val UTC: TimeZone = TimeZone.getTimeZone("UTC")
        val CARDS = NowUiState(
            cards = NowDecisions.all.map { decision -> NowCard.of(decision, NOW) },
            counts = NowDecisions.counts,
            fetchedAt = NOW,
            hasAnswer = true
        )
    }
}
