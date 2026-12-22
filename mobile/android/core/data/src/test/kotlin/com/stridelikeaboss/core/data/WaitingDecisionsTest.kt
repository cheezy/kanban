package com.stridelikeaboss.core.data

import android.database.sqlite.SQLiteCantOpenDatabaseException
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.network.generated.models.DecisionListResponse
import com.stridelikeaboss.core.network.strideJson
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** What the widget reads of the cached decisions. */
@RunWith(AndroidJUnit4::class)
class WaitingDecisionsTest {
    @get:Rule
    internal val rule = CacheRule()

    @Test
    fun `the count the ids and the fetch time are the cached list's`() = runTest {
        val waiting = stored(fixture()).waitingDecisions()

        assertEquals(4, waiting?.waiting)
        assertEquals(CacheRule.NOW, waiting?.fetchedAt)
        assertEquals(
            listOf(
                WaitingDecision("review", "W101", taskId = 4812, boardId = 12, holdsUp = 2),
                WaitingDecision("released", "W104", taskId = 4813, boardId = 12, holdsUp = 0),
                WaitingDecision("claim_expired", "D21", taskId = 4814, boardId = 12, holdsUp = 0),
                WaitingDecision("hook_failed", "W105", taskId = 4815, boardId = 12, holdsUp = 1),
                WaitingDecision("ready_empty", null, taskId = null, boardId = 12, holdsUp = 0)
            ),
            waiting?.items
        )
    }

    @Test
    fun `no title agent or board name is read`() = runTest {
        val text = stored(fixture()).waitingDecisions().toString()

        val shown = listOf("Add a sign-in screen", "Fix the empty review list", "Claude", "Stride Development")
            .filter { private -> private in text }
        assertEquals(emptyList<String>(), shown)
        assertTrue(text.contains("W101"))
    }

    @Test
    fun `a kind the app does not know is left out and still counted`() = runTest {
        val body = fixture().replace("\"kind\": \"released\"", "\"kind\": \"poll\"")

        val waiting = stored(body).waitingDecisions()

        assertEquals(4, waiting?.waiting)
        assertEquals(listOf("review", "claim_expired", "hook_failed", "ready_empty"), waiting?.items?.map { it.kind })
    }

    @Test
    fun `a count below 0 reads as 0`() = runTest {
        val body = fixture().replace("\"waiting\": 4", "\"waiting\": -4").replace("\"holds_up\": 2", "\"holds_up\": -2")

        val waiting = stored(body).waitingDecisions()

        assertEquals(0, waiting?.waiting)
        assertEquals(0, waiting?.items?.first()?.holdsUp)
    }

    @Test
    fun `an empty cache reads as nothing`() = runTest {
        assertNull(rule.cache().waitingDecisions())
    }

    @Test
    fun `a wiped cache reads as nothing`() = runTest {
        val cache = stored(fixture())

        cache.wipe()

        assertNull(cache.waitingDecisions())
    }

    @Test
    fun `a cache that cannot open is unavailable, never empty`() = runTest {
        val cache = rule.cache(openDatabase = { throw SQLiteCantOpenDatabaseException("unable to open database file") })

        try {
            cache.waitingDecisions()
        } catch (_: CacheException.Unavailable) {
            return@runTest
        }
        fail("read an unavailable cache")
    }

    private suspend fun stored(body: String): Cache {
        val cache = rule.cache()
        val response = strideJson.decodeFromString(DecisionListResponse.serializer(), body)
        cache.store(response, CacheKey.decisions, cache.epoch(), CacheRule.NOW)
        return cache
    }

    private fun fixture(): String =
        requireNotNull(javaClass.getResource("/listMyDecisions.json")) { "no fixture" }.readText()
}
