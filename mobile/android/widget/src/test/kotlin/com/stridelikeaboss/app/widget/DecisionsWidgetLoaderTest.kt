package com.stridelikeaboss.app.widget

import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.data.WaitingDecisions
import java.io.IOException
import java.time.Clock
import java.time.Duration
import java.time.ZoneOffset
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith

/** What the widget reads, in which order, and what a store that fails makes it show. */
@RunWith(AndroidJUnit4::class)
class DecisionsWidgetLoaderTest {
    private var unlocked = true
    private var tokenReads = 0
    private var cacheReads = 0
    private var cached: WaitingDecisions? = WidgetSamples.list()

    @Test
    fun `a signed-in phone shows the cached list at the clock's time`() = runTest {
        cached = WidgetSamples.list(age = Duration.ofDays(3))

        assertEquals(WidgetSamples.data(age = Duration.ofDays(3)), loader(flowOf(true)).load())
    }

    @Test
    fun `before the first unlock neither store is read`() = runTest {
        unlocked = false

        assertEquals(DecisionsWidgetData.Unavailable, loader(flowOf(true)).load())
        assertEquals(0, tokenReads)
        assertEquals(0, cacheReads)
    }

    @Test
    fun `the first load after the unlock shows the list`() = runTest {
        val loader = loader(flowOf(true))
        unlocked = false
        loader.load()

        unlocked = true

        assertEquals(WidgetSamples.data(), loader.load())
    }

    @Test
    fun `a token store that fails is unavailable, never signed out`() = runTest {
        val locked = flow<Boolean> { throw IOException("the Keystore refuses for now") }

        assertEquals(DecisionsWidgetData.Unavailable, loader(locked).load())
        assertEquals("the cache stays closed", 0, cacheReads)
    }

    @Test
    fun `a cache that fails is unavailable, never empty`() = runTest {
        val loader = DecisionsWidgetLoader({ true }, flowOf(true), { throw IOException("the disk is full") }, CLOCK)

        assertEquals(DecisionsWidgetData.Unavailable, loader.load())
    }

    @Test
    fun `signed out never reads the cache`() = runTest {
        assertEquals(DecisionsWidgetData.SignedOut, loader(flowOf(false)).load())
        assertEquals(0, cacheReads)
    }

    @Test
    fun `a sign-out while the widget is placed shows the sign-in entry on the next load`() = runTest {
        val signedIn = MutableStateFlow(true)
        val loader = loader(signedIn)
        assertEquals(WidgetSamples.data(), loader.load())

        // The list is still cached here, as it is until the sign-out's wipe has run.
        signedIn.value = false

        assertEquals(DecisionsWidgetData.SignedOut, loader.load())
    }

    @Test
    fun `a sign-in whose list is not cached yet asks to open Stride`() = runTest {
        cached = null

        assertEquals(DecisionsWidgetData.NotLoaded, loader(flowOf(true)).load())
    }

    @Test
    fun `a cancelled load is not swallowed`() = runTest {
        val cancelled = flow<Boolean> { throw CancellationException("the session ended") }

        try {
            loader(cancelled).load()
            fail("the cancellation was swallowed")
        } catch (e: CancellationException) {
            assertEquals("the session ended", e.message)
        }
    }

    @Test
    fun `the widget's state is loaded again at each read`() = runTest {
        var loads = 0
        val state = DecisionsWidgetState { if (loads++ == 0) DecisionsWidgetData.NotLoaded else WidgetSamples.data() }
        val store = state.getDataStore(WidgetSamples.context, "appWidget-1")

        assertEquals(DecisionsWidgetData.NotLoaded, store.data.first())
        assertEquals(WidgetSamples.data(), store.data.first())
    }

    @Test
    fun `the widget's state writes no file`() = runTest {
        val state = DecisionsWidgetState { DecisionsWidgetData.SignedOut }
        state.getDataStore(WidgetSamples.context, "appWidget-1").data.first()

        val file = state.getLocation(WidgetSamples.context, "appWidget-1")

        assertFalse(file.exists())
        assertEquals("a restore never brings one back", WidgetSamples.context.noBackupFilesDir, file.parentFile)
    }

    @Test
    fun `nothing can be stored as the widget's state`() = runTest {
        val store = DecisionsWidgetState { DecisionsWidgetData.SignedOut }
            .getDataStore(ApplicationProvider.getApplicationContext(), "appWidget-1")

        val refused = try {
            store.updateData { DecisionsWidgetData.NotLoaded }
            false
        } catch (_: IllegalStateException) {
            true
        }

        assertTrue(refused)
    }

    private fun loader(signedIn: Flow<Boolean>) = DecisionsWidgetLoader(
        isUnlocked = { unlocked },
        signedIn = flow {
            tokenReads++
            signedIn.collect { answer -> emit(answer) }
        },
        decisions = {
            cacheReads++
            cached
        },
        clock = CLOCK
    )

    private companion object {
        val CLOCK: Clock = Clock.fixed(WidgetSamples.NOW, ZoneOffset.UTC)
    }
}
