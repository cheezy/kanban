package com.stridelikeaboss.feature.now

import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.data.CachedInbox
import com.stridelikeaboss.core.data.DecisionInbox
import com.stridelikeaboss.core.data.DecisionLoad
import com.stridelikeaboss.core.data.DecisionSource
import com.stridelikeaboss.core.data.toInbox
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
        val viewModel = NowViewModel(Lazy { FixtureDecisions() }, Clock.fixed(FETCHED, ZoneOffset.UTC))
        compose.setContent {
            StrideTheme { NowRoute(viewModel, NowNavigator { destination -> opened += destination }) }
        }
        compose.runOnIdle { viewModel.start() }

        compose.waitUntil(WAIT_MILLIS) { viewModel.uiState.value.cards.isNotEmpty() }
        compose.onNodeWithText(REVIEW_TITLE, useUnmergedTree = true).performClick()

        compose.runOnIdle { assertEquals(listOf(NowDestination.Review(REVIEW_TASK)), opened) }
    }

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
        val FETCHED: Instant = Instant.parse("2026-12-11T10:00:00Z")
    }
}
