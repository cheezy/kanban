package com.stridelikeaboss.app.widget

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith

/** What a push, Now, a sign-in and a sign-out do to the placed widgets: the messaging service calls [refresh]. */
@RunWith(AndroidJUnit4::class)
class DecisionsWidgetRefresherTest {
    private val updated = mutableListOf<Int>()

    @Test
    fun `a push refresh updates every placed widget`() = runTest {
        refresher(placed = listOf(4, 7, 9)).refresh()
        runCurrent()

        assertEquals(listOf(4, 7, 9), updated)
    }

    @Test
    fun `the placed widgets are asked for at each refresh`() = runTest {
        val placed = mutableListOf(4)
        val refresher = refresher(placed)
        refresher.refresh()
        runCurrent()

        placed += 7
        refresher.refresh()
        runCurrent()

        assertEquals(listOf(4, 4, 7), updated)
    }

    @Test
    fun `with no widget placed nothing is updated`() = runTest {
        refresher(placed = emptyList()).refresh()
        runCurrent()

        assertEquals(emptyList<Int>(), updated)
    }

    @Test
    fun `one widget that fails leaves the others updated`() = runTest {
        val refresher = DecisionsWidgetRefresher(backgroundScope, { listOf(4, 7, 9) }) { id ->
            require(id != 7) { "removed meanwhile" }
            updated += id
        }

        refresher.updatePlaced()

        assertEquals(listOf(4, 9), updated)
    }

    @Test
    fun `a cancelled update ends the refresh`() = runTest {
        val refresher = DecisionsWidgetRefresher(backgroundScope, { listOf(4, 7) }) { id ->
            updated += id
            throw CancellationException("the work was stopped")
        }

        try {
            refresher.updatePlaced()
            fail("the cancellation was swallowed")
        } catch (_: CancellationException) {
            assertEquals(listOf(4), updated)
        }
    }

    @Test
    fun `an app with no widget placed stores nothing for a refresh`() = runTest {
        val context = ApplicationProvider.getApplicationContext<Context>()

        DecisionsWidgetRefresher.create(context, backgroundScope).updatePlaced()

        assertTrue(context.filesDir.list().isNullOrEmpty())
        assertTrue(context.databaseList().isEmpty())
    }

    private fun TestScope.refresher(placed: List<Int>) =
        DecisionsWidgetRefresher(backgroundScope, { placed.toList() }) { id -> updated += id }
}
