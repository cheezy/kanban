package com.stridelikeaboss.feature.now

import android.os.Bundle
import androidx.lifecycle.SavedStateHandle
import androidx.test.ext.junit.runners.AndroidJUnit4
import dagger.Lazy
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/** An open reply after Android ended the app's process: the next view model has only what the last one saved. */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(AndroidJUnit4::class)
class NowSavedReplyTest {
    private val main = StandardTestDispatcher()
    private val source = FakeDecisions()
    private var saved = SavedStateHandle()
    private val viewModel by lazy(::model)

    @Before
    fun setMain() {
        Dispatchers.setMain(main)
    }

    @After
    fun resetMain() {
        Dispatchers.resetMain()
    }

    @Test
    fun `the open reply and its draft come back after the process ended`() = runTest(main) {
        replying()

        val again = reborn()
        assertNull(again.uiState.value.sheet)
        started(again)

        assertEquals(NowSheet.Reply(TASK, "W2688", RELEASED.content.title, DRAFT), again.uiState.value.sheet)
    }

    @Test
    fun `a dismissed reply does not come back`() = runTest(main) {
        replying()
        viewModel.dismissSheet()

        val again = reborn()
        started(again)

        assertNull(again.uiState.value.sheet)
    }

    @Test
    fun `a reply whose card has gone does not come back`() = runTest(main) {
        replying()
        source.answer =
            { FakeDecisions.Answer.Inbox(NowDecisions.inbox(NowDecisions.all - NowDecisions.released), NOW) }

        val again = reborn()
        started(again)
        source.answer = { FakeDecisions.Answer.Inbox(NowDecisions.inbox(), NOW) }
        started(again)

        assertNull(again.uiState.value.sheet)
    }

    @Test
    fun `a sign-out before the cards come forgets the draft`() = runTest(main) {
        replying()

        val again = reborn()
        again.forget()
        started(again)

        assertNull(again.uiState.value.sheet)
    }

    @Test
    fun `a tap from outside the app opens its card, not the reply`() = runTest(main) {
        replying()

        val again = reborn()
        again.focus("claim-2702")
        started(again)

        assertNull(again.uiState.value.sheet)
    }

    @Test
    fun `a tap from outside the app that names no card closes the reply too`() = runTest(main) {
        replying()

        val again = reborn()
        again.focus(null)
        started(again)

        assertNull(again.uiState.value.sheet)
    }

    @Test
    fun `a process that ends twice before the cards come still keeps the draft`() = runTest(main) {
        replying()
        reborn()

        val again = reborn()
        started(again)

        assertEquals(DRAFT, (again.uiState.value.sheet as? NowSheet.Reply)?.draft)
    }

    @Test
    fun `only the task's id and the draft are kept`() = runTest(main) {
        replying()

        val kept = requireNotNull(saved.savedStateProvider().saveState().let(::reply))

        assertEquals(setOf("task", "draft"), kept.keySet())
        assertEquals(TASK, kept.getInt("task"))
        assertEquals(DRAFT, kept.getString("draft"))
    }

    private fun model() = NowViewModel(Lazy { source }, Lazy { FakeTaskActions() }, FIXED_CLOCK, saved)

    /** Ends the process: a new view model over what the last one saved. */
    private fun reborn(): NowViewModel {
        val kept = saved.savedStateProvider().saveState()
        saved = SavedStateHandle.createHandle(kept, null)
        return model()
    }

    /** The reply inside the handle's own bundle, which keeps its keys and its values in two lists. */
    private fun reply(state: Bundle): Bundle? = SavedStateHandle.createHandle(state, null)[KeptReply.KEY]

    private fun TestScope.replying() {
        started(viewModel)
        viewModel.act(RELEASED, NowAction.REPLY)
        viewModel.updateDraft(DRAFT)
    }

    private fun TestScope.started(viewModel: NowViewModel) {
        viewModel.start()
        testScheduler.advanceUntilIdle()
    }

    private companion object {
        const val DRAFT = "返信は後で"
        const val TASK = 2688
        val RELEASED = NowCard.of(NowDecisions.released, NOW)
    }
}
