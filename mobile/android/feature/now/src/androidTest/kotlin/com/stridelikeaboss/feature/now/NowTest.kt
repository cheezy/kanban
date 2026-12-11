package com.stridelikeaboss.feature.now

import androidx.compose.material3.Button
import androidx.compose.material3.Text
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotFocused
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performTextInput
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.stridelikeaboss.core.data.CachedInbox
import com.stridelikeaboss.core.data.DecisionInbox
import com.stridelikeaboss.core.data.DecisionLoad
import com.stridelikeaboss.core.data.DecisionSource
import com.stridelikeaboss.core.data.TaskActionRepository
import com.stridelikeaboss.core.data.toInbox
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import dagger.Lazy
import java.time.Clock
import java.time.Instant
import java.time.ZoneOffset
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.flow.flowOf
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Now on a device, over the shared fixtures, with a real view model and the screen a person taps. */
@RunWith(AndroidJUnit4::class)
class NowTest {
    @get:Rule
    val compose = createComposeRule()

    private val opened = mutableListOf<NowDestination>()

    @Before
    fun checks() {
        compose.enableAccessibilityChecks()
    }

    @Test
    fun opensAReviewFromAReviewCard() {
        showNow()

        compose.onNodeWithText(REVIEW_TITLE, useUnmergedTree = true).performClick()

        compose.runOnIdle { assertEquals(listOf(NowDestination.Review(REVIEW_TASK)), opened) }
    }

    @Test
    fun repliesFromAReleasedCard() {
        val viewModel = showNow()
        val reply = string(DesignR.string.now_reply)

        compose.onNodeWithTag(NowTags.LIST).performScrollToNode(hasText(reply))
        compose.onNodeWithText(reply).performClick()
        compose.onNodeWithTag(NowSheetTags.REPLY_FIELD).performTextInput("Board currency, please.")
        compose.onNodeWithText(string(DesignR.string.now_reply_send)).performClick()

        compose.waitUntil(WAIT_MILLIS) { viewModel.uiState.value.notice == NowNotice.REPLY_SENT }
        compose.onNodeWithTag(NowSheetTags.REPLY_FIELD).assertDoesNotExist()
    }

    @Test
    fun opensTheReplySheetWithoutFocusingItsField() {
        var state by mutableStateOf(NowUiState())
        compose.setContent {
            StrideTheme {
                Button(onClick = { state = NowUiState(sheet = REPLY) }) { Text(REPLY.title) }
                NowSheetHost(state, onDraft = {}, onSend = {}, onDismiss = {})
            }
        }

        compose.onNodeWithText(REPLY.title).performClick()

        compose.onNodeWithTag(NowSheetTags.REPLY_FIELD).assertIsDisplayed().assertIsNotFocused()
    }

    /** Now over the fixtures, as the app shows it, once its cards are in. */
    private fun showNow(): NowViewModel {
        val viewModel = NowViewModel(
            Lazy { FixtureDecisions() },
            Lazy { TaskActionRepository.create(FixtureStrideApi()) },
            Clock.fixed(FETCHED, ZoneOffset.UTC)
        )
        compose.setContent {
            StrideTheme { NowRoute(viewModel, NowNavigator { destination -> opened += destination }) }
        }
        compose.runOnIdle { viewModel.start() }
        compose.waitUntil(WAIT_MILLIS) { viewModel.uiState.value.cards.isNotEmpty() }
        return viewModel
    }

    private fun string(id: Int): String = InstrumentationRegistry.getInstrumentation().targetContext.getString(id)

    /** The decisions the shared fixtures hold, always online, with nothing pushed or kept. */
    private class FixtureDecisions : DecisionSource {
        override suspend fun load(show: (DecisionInbox, Instant) -> Boolean): DecisionLoad {
            show(FixtureStrideApi().listMyDecisions().data.toInbox(SERVER), FETCHED)
            return DecisionLoad.Loaded
        }

        override suspend fun cached(): CachedInbox? = null

        override fun live(): Flow<DecisionInbox> = emptyFlow()

        override fun reconnects(): Flow<Unit> = emptyFlow()

        override fun online(): Flow<Boolean> = flowOf(true)
    }

    private companion object {
        const val SERVER = "https://www.stridelikeaboss.com"
        const val REVIEW_TITLE = "Add a sign-in screen"
        const val REVIEW_TASK = 4812
        const val WAIT_MILLIS = 5_000L
        val REPLY = NowSheet.Reply(2688, "W2688", "Convert invoice totals to board currency")
        val FETCHED: Instant = Instant.parse("2026-12-11T10:00:00Z")
    }
}
