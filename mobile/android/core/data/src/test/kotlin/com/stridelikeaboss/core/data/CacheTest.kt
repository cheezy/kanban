package com.stridelikeaboss.core.data

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import com.stridelikeaboss.core.network.generated.models.DecisionListResponse
import com.stridelikeaboss.core.network.strideJson
import java.time.Instant
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.joinAll
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class CacheTest {
    @get:Rule
    internal val rule = CacheRule()

    private val api = FixtureStrideApi()

    @Test
    fun `stores and reads the decisions list with its fetch time`() = runTest {
        val cache = rule.cache()
        val decisions = api.listMyDecisions()
        val fetchedAt = Instant.parse("2026-12-10T08:15:00Z")

        cache.store(decisions, CacheKey.decisions, cache.epoch(), fetchedAt)

        assertEquals(Cached(decisions, fetchedAt), cache.cached(CacheKey.decisions))
    }

    @Test
    fun `an answer with an empty optional field reads back the same`() = runTest {
        val cache = rule.cache()
        val boards = FixtureStrideApi(replacing = mapOf("listMyBoards" to NO_WORKSPACE)).listMyBoards()

        cache.store(boards, CacheKey.boards, cache.epoch())

        assertNull(boards.`data`.single().workspace)
        assertEquals(boards, cache.cached(CacheKey.boards)?.value)
    }

    @Test
    fun `a copy stored with explicit nulls still reads`() = runTest {
        val cache = rule.cache()
        val raw = CacheKey(CacheKind.Boards, "me", JsonElement.serializer())
        cache.store(strideJson.parseToJsonElement(NO_WORKSPACE), raw, cache.epoch())

        assertEquals("Mine", cache.cached(CacheKey.boards)?.value?.`data`?.single()?.name)
    }

    @Test
    fun `a store with no fetch time given keeps the clock's time`() = runTest {
        val cache = rule.cache()

        cache.store(api.listMyReviews(), CacheKey.reviewQueue, cache.epoch())

        assertEquals(CacheRule.NOW, cache.cached(CacheKey.reviewQueue)?.fetchedAt)
    }

    @Test
    fun `the database lives in the app's private databases folder`() = runTest {
        val cache = rule.cache()

        cache.store(api.listMyDecisions(), CacheKey.decisions, cache.epoch())

        assertTrue(rule.storeFile.exists())
        assertTrue(rule.storeFile.canonicalPath.startsWith(rule.context.dataDir.canonicalPath))
    }

    @Test
    fun `the app's cache keeps its file under its name and deletes it on a wipe`() = runTest {
        val cache = Cache.create(rule.context, rule.dispatcher)
        cache.store(api.listMyDecisions(), CacheKey.decisions, cache.epoch())
        assertTrue(rule.storeFile.exists())

        cache.wipe()

        assertTrue(rule.context.databaseList().isEmpty())
    }

    @Test
    fun `the app's cache pays a scrub owed from its last launch`() = runTest {
        rule.marker.parentFile?.mkdirs()
        rule.marker.createNewFile()
        val cache = Cache.create(rule.context, rule.dispatcher)

        cache.store("review", reviewText(REVIEW), cache.epoch())

        assertFalse(rule.marker.exists())
    }

    @Test
    fun `an empty cache reads as nothing cached`() = runTest {
        val cache = rule.cache()

        assertNull(cache.cached(CacheKey.decisions))
        assertNull(cache.cached(CacheKey.review(REVIEW)))
        assertNull(cache.cached(reviewText(REVIEW)))
    }

    @Test
    fun `nothing is opened or written until the first call`() {
        rule.cache()

        assertTrue(rule.context.databaseList().isEmpty())
    }

    @Test
    fun `keeps only the last 20 opened reviews`() = runTest {
        val cache = rule.cache()
        val epoch = cache.epoch()
        storeReviews(cache, 1..LIMIT + 1, epoch)

        assertNull(cache.cached(reviewText(1)))
        assertEquals("review 2", cache.cached(reviewText(2))?.value)
        assertEquals("review 21", cache.cached(reviewText(LIMIT + 1))?.value)
    }

    @Test
    fun `the review just stored is kept even when it was fetched before the others`() = runTest {
        val cache = rule.cache()
        val epoch = cache.epoch()
        storeReviews(cache, 1..LIMIT, epoch, after = 1)

        cache.store("review 99", reviewText(99), epoch, at(0))

        assertEquals("review 99", cache.cached(reviewText(99))?.value)
        assertNull(cache.cached(reviewText(1)))
        assertEquals("review 2", cache.cached(reviewText(2))?.value)
    }

    @Test
    fun `evicting a review removes its files`() = runTest {
        val cache = rule.cache()
        val epoch = cache.epoch()
        cache.store("review 1", reviewText(1), epoch, at(1))
        cache.store("diff", fileText(1, 0, "v1"), epoch, at(1))

        storeReviews(cache, 2..LIMIT + 1, epoch)

        assertNull(cache.cached(fileText(1, 0, "v1")))
    }

    @Test
    fun `wipe removes everything`() = runTest {
        val cache = rule.cache()
        val epoch = cache.epoch()
        cache.store(api.listMyDecisions(), CacheKey.decisions, epoch)
        cache.store("review", reviewText(REVIEW), epoch)
        cache.store("diff", fileText(REVIEW, 0, "v1"), epoch)

        cache.wipe()

        assertNull(cache.cached(CacheKey.decisions))
        assertNull(cache.cached(reviewText(REVIEW)))
        assertNull(cache.cached(fileText(REVIEW, 0, "v1")))
    }

    @Test
    fun `wipe deletes the database file`() = runTest {
        val cache = rule.cache()
        cache.store(api.listMyDecisions(), CacheKey.decisions, cache.epoch())

        cache.wipe()

        assertTrue(rule.context.databaseList().isEmpty())
    }

    @Test
    fun `a store that set out before a wipe is refused`() = runTest {
        val cache = rule.cache()
        val before = cache.epoch()

        cache.wipe()

        failure<CacheException.Superseded> { cache.store(api.listMyDecisions(), CacheKey.decisions, before) }
        assertNull(cache.cached(CacheKey.decisions))
    }

    @Test
    fun `a store that set out after a wipe is kept`() = runTest {
        val cache = rule.cache()
        cache.wipe()

        succeeds { cache.store(api.listMyDecisions(), CacheKey.decisions, cache.epoch()) }

        assertEquals(api.listMyDecisions(), cache.cached(CacheKey.decisions)?.value)
    }

    @Test
    fun `an entry that no longer decodes is dropped`() = runTest {
        val cache = rule.cache()
        val decisions = textKey(CacheKind.Decisions, "me")
        cache.store("an older shape", decisions, cache.epoch())

        assertNull(cache.cached(CacheKey.decisions))
        assertNull(cache.cached(decisions))
    }

    @Test
    fun `an entry whose date no longer parses is dropped`() = runTest {
        val cache = rule.cache()
        val raw = CacheKey(CacheKind.Decisions, "me", JsonElement.serializer())
        cache.store(withoutOffset(api), raw, cache.epoch())

        assertNull(cache.cached(CacheKey.decisions))
        assertNull(cache.cached(raw))
    }

    @Test
    fun `a review that no longer decodes is dropped with its files`() = runTest {
        val cache = rule.cache()
        val epoch = cache.epoch()
        cache.store("an older shape", reviewText(REVIEW), epoch)
        cache.store("diff", fileText(REVIEW, 0, "v1"), epoch)

        assertNull(cache.cached(CacheKey.review(REVIEW)))
        assertNull(cache.cached(fileText(REVIEW, 0, "v1")))
    }

    @Test
    fun `a file can't be stored without its review`() = runTest {
        val cache = rule.cache()

        failure<CacheException.ParentNotCached> { cache.store("diff", fileText(REVIEW, 0, "v1"), cache.epoch()) }
        assertNull(cache.cached(fileText(REVIEW, 0, "v1")))
    }

    @Test
    fun `a file is stored while its review is cached`() = runTest {
        val cache = rule.cache()
        val review = api.getMyReview(REVIEW)
        val version = requireNotNull(review.`data`.filesVersion)
        val file = CacheKey.reviewFile(REVIEW, 0, version)
        val diff = api.getMyReviewFile(REVIEW, 0, version)
        val epoch = cache.epoch()

        cache.store(review, CacheKey.review(REVIEW), epoch)
        cache.store(diff, file, epoch)

        assertEquals(diff, cache.cached(file)?.value)
    }

    @Test
    fun `a newer files version drops the older files`() = runTest {
        val cache = rule.cache()
        val epoch = cache.epoch()
        cache.store("review", reviewText(REVIEW), epoch)
        cache.store("old diff", fileText(REVIEW, 0, "v1"), epoch)
        cache.store("old diff 2", fileText(REVIEW, 1, "v1"), epoch)

        cache.store("new diff", fileText(REVIEW, 0, "v2"), epoch)

        assertNull(cache.cached(fileText(REVIEW, 0, "v1")))
        assertNull(cache.cached(fileText(REVIEW, 1, "v1")))
        assertEquals("new diff", cache.cached(fileText(REVIEW, 0, "v2"))?.value)
    }

    @Test
    fun `files of the same version are kept together`() = runTest {
        val cache = rule.cache()
        val epoch = cache.epoch()
        cache.store("review", reviewText(REVIEW), epoch)
        cache.store("diff 0", fileText(REVIEW, 0, "v1"), epoch)

        cache.store("diff 1", fileText(REVIEW, 1, "v1"), epoch)

        assertEquals("diff 0", cache.cached(fileText(REVIEW, 0, "v1"))?.value)
    }

    @Test
    fun `forgetting a review removes its files`() = runTest {
        val cache = rule.cache()
        val epoch = cache.epoch()
        cache.store("review", reviewText(REVIEW), epoch)
        cache.store("diff", fileText(REVIEW, 0, "v1"), epoch)
        cache.store("other review", reviewText(OTHER), epoch)

        cache.forgetReview(REVIEW)

        assertNull(cache.cached(reviewText(REVIEW)))
        assertNull(cache.cached(fileText(REVIEW, 0, "v1")))
        assertEquals("other review", cache.cached(reviewText(OTHER))?.value)
    }

    @Test
    fun `a review load that set out before the review was forgotten is refused`() = runTest {
        val cache = rule.cache()
        val before = cache.epoch()

        cache.forgetReview(REVIEW)

        failure<CacheException.Superseded> { cache.store("late", reviewText(REVIEW), before) }
        assertNull(cache.cached(reviewText(REVIEW)))
    }

    @Test
    fun `a file load that set out before its review was forgotten is refused`() = runTest {
        val cache = rule.cache()
        val before = cache.epoch()
        cache.store("review", reviewText(REVIEW), before)
        cache.forgetReview(REVIEW)
        cache.store("reopened", reviewText(REVIEW), cache.epoch())

        failure<CacheException.Superseded> { cache.store("late diff", fileText(REVIEW, 0, "v1"), before) }
    }

    @Test
    fun `a review load that set out after the forget is kept`() = runTest {
        val cache = rule.cache()
        cache.forgetReview(REVIEW)

        succeeds { cache.store("reopened", reviewText(REVIEW), cache.epoch()) }

        assertEquals("reopened", cache.cached(reviewText(REVIEW))?.value)
    }

    @Test
    fun `forgetting one review leaves other loads alone`() = runTest {
        val cache = rule.cache()
        val before = cache.epoch()

        cache.forgetReview(REVIEW)
        succeeds { cache.store("other", reviewText(OTHER), before) }

        assertEquals("other", cache.cached(reviewText(OTHER))?.value)
    }

    @Test
    fun `a store queued behind a wipe is refused`() = runTest {
        val cache = rule.cache()
        val key = textKey(CacheKind.Decisions, "me")
        val before = cache.epoch()

        // Each call starts at once and waits on the cache's lock, which the first holds, in the order they came.
        val holding = launch(start = CoroutineStart.UNDISPATCHED) { cache.forgetReview(REVIEW) }
        val wipe = launch(start = CoroutineStart.UNDISPATCHED) { cache.wipe() }
        val late = launch(start = CoroutineStart.UNDISPATCHED) { storeUnlessWiped(cache, "late", key, before) }
        joinAll(holding, wipe, late)

        assertNull(cache.cached(key))
    }

    /** A wipe between [since] and this store refuses it, as it should. */
    private suspend fun <T> storeUnlessWiped(cache: Cache, value: T, key: CacheKey<T>, since: CacheEpoch) {
        try {
            cache.store(value, key, since)
        } catch (_: CacheException.Superseded) {
            // Refused by a wipe that came between.
        }
    }

    /** Stores review `id` for each of [ids], fetched `id + after` minutes past [CacheRule.NOW]. */
    private suspend fun storeReviews(cache: Cache, ids: IntRange, epoch: CacheEpoch, after: Int = 0) {
        for (id in ids) cache.store("review $id", reviewText(id), epoch, at(id + after))
    }

    private fun at(minute: Int): Instant = CacheRule.NOW.plusSeconds(minute * 60L)

    private companion object {
        /** Section 11's "last 20", written out rather than read from the cache. */
        const val LIMIT = 20
        const val REVIEW = 4812
        const val OTHER = 4813

        /** One board of no workspace, its field written as an explicit null. */
        const val NO_WORKSPACE = """{"data":[{"id":12,"name":"Mine","access":"owner","group":"personal",""" +
            """"workspace":null,"counts":{"backlog":0,"ready":0,"doing":0,"review":0,"done":0},"idle_agents":0}]}"""
    }
}

/** The decisions fixture with its first item's `since` written without an offset, which no longer parses. */
private suspend fun withoutOffset(api: FixtureStrideApi): JsonElement {
    val json = strideJson.encodeToJsonElement(DecisionListResponse.serializer(), api.listMyDecisions()).jsonObject
    val data = json.getValue("data").jsonObject
    val items = data.getValue("items").jsonArray
    val first = JsonObject(items.first().jsonObject + ("since" to JsonPrimitive("2026-11-18T09:30:00")))
    val changed = JsonObject(data + ("items" to JsonArray(listOf(first) + items.drop(1))))
    return JsonObject(json + ("data" to changed))
}
