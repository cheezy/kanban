package com.stridelikeaboss.app.widget

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.app.widget.DecisionsWidgetLayout.MEDIUM
import com.stridelikeaboss.app.widget.DecisionsWidgetLayout.SMALL
import com.stridelikeaboss.core.push.RouteKeys
import java.time.Duration
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config

/** What the widget says in each state, in English words, before anything is dropped for room. */
@RunWith(AndroidJUnit4::class)
class DecisionsWidgetDataTest {
    @Test
    fun `small shows counts by kind`() {
        val face = WidgetSamples.face(WidgetSamples.data(), SMALL)

        assertEquals("5", face.count)
        assertEquals("waiting on you", face.heading)
        assertEquals("1 review · 3 problems", face.note)
        assertEquals(emptyList<DecisionsWidgetRow>(), face.rows)
    }

    @Test
    fun `medium shows the top three`() {
        val face = WidgetSamples.face(WidgetSamples.data(), MEDIUM)

        assertEquals("Waiting on you", face.heading)
        assertEquals("5", face.count)
        assertEquals(
            listOf(
                "W2701" to "Review · holds up 3",
                "W2702" to "Claim expired · holds up 2",
                "G509" to "Goal hook failed"
            ),
            face.rows.map { row -> row.identifier to row.text }
        )
        assertNull(face.note)
    }

    @Test
    fun `signed out shows the sign-in entry`() {
        val data = DecisionsWidgetData.SignedOut

        assertEquals(message("Sign in to see what is waiting on you.", SMALL), WidgetSamples.face(data, SMALL))
        assertEquals(message("Sign in to see what is waiting on you.", MEDIUM), WidgetSamples.face(data, MEDIUM))
    }

    @Test
    fun `rows never show titles`() {
        // core:data's WaitingDecisionsTest holds that no title reaches this module; here a row of each kind is words alone.
        val rows = listOf(WidgetSamples.FIVE.take(3), WidgetSamples.FIVE.drop(3))
            .flatMap { items -> WidgetSamples.face(WidgetSamples.data(items), MEDIUM).rows }
            .map { row -> "${row.identifier} ${row.text}" }

        assertEquals(
            listOf(
                "W2701 Review · holds up 3",
                "W2702 Claim expired · holds up 2",
                "G509 Goal hook failed",
                "W2703 Released by agent · holds up 1",
                "null Ready is empty"
            ),
            rows
        )
    }

    @Test
    fun `nothing cached shows Open Stride`() {
        val data = DecisionsWidgetData.NotLoaded

        assertEquals(message("Open Stride to see what is waiting on you.", SMALL), WidgetSamples.face(data, SMALL))
        assertEquals(message("Open Stride to see what is waiting on you.", MEDIUM), WidgetSamples.face(data, MEDIUM))
    }

    @Test
    fun `before the first unlock shows the title alone`() {
        val data = DecisionsWidgetData.Unavailable

        assertEquals(DecisionsWidgetFace(SMALL, "Waiting on you"), WidgetSamples.face(data, SMALL))
        assertEquals(DecisionsWidgetFace(MEDIUM, "Waiting on you"), WidgetSamples.face(data, MEDIUM))
    }

    @Test
    fun `reviews alone show no problems`() {
        val data = WidgetSamples.data(listOf(WidgetSamples.REVIEW, WidgetSamples.REVIEW))

        assertEquals("2 reviews", WidgetSamples.face(data, SMALL).note)
    }

    @Test
    fun `problems alone show no reviews`() {
        val data = WidgetSamples.data(listOf(WidgetSamples.HOOK))

        assertEquals("1 problem", WidgetSamples.face(data, SMALL).note)
    }

    @Test
    fun `an empty Ready column is neither a review nor a problem`() {
        val data = WidgetSamples.data(listOf(WidgetSamples.READY_EMPTY))

        assertNull(WidgetSamples.face(data, SMALL).note)
        assertEquals("1", WidgetSamples.face(data, SMALL).count)
    }

    @Test
    fun `the count is the server's, not the number of rows`() {
        val data = WidgetSamples.data(waiting = 1234)

        assertEquals("1,234", WidgetSamples.face(data, SMALL).count)
        assertEquals("1,234", WidgetSamples.face(data, MEDIUM).count)
    }

    @Test
    @Config(qualifiers = "de")
    fun `the count and the words follow the phone's language`() {
        val face = WidgetSamples.face(WidgetSamples.data(waiting = 1234), SMALL)

        assertEquals("1.234", face.count)
        assertEquals("für Sie offen", face.heading)
    }

    @Test
    fun `a kind this app does not know is skipped`() {
        val data = WidgetSamples.data(listOf(WidgetSamples.REVIEW.copy(kind = "poll"), WidgetSamples.HOOK))

        assertEquals(listOf("G509"), data.rows.map { row -> row.identifier })
        assertEquals("still counted, as the server counts it", 2, data.waiting)
    }

    @Test
    fun `zero shows Nothing is waiting on you`() {
        val data = WidgetSamples.data(emptyList())

        assertEquals(NOTHING, WidgetSamples.face(data, SMALL).note)
        assertEquals(NOTHING, WidgetSamples.face(data, MEDIUM).note)
    }

    @Test
    fun `zero shows the count 0 and no rows`() {
        val face = WidgetSamples.face(WidgetSamples.data(emptyList()), MEDIUM)

        assertEquals("0", face.count)
        assertEquals(emptyList<DecisionsWidgetRow>(), face.rows)
    }

    @Test
    fun `a negative count reads as zero`() {
        val data = WidgetSamples.data(emptyList(), waiting = -1)

        assertEquals("0", WidgetSamples.face(data, SMALL).count)
        assertEquals(NOTHING, WidgetSamples.face(data, SMALL).note)
    }

    @Test
    fun `a stale zero shows its age in place of the message`() {
        val data = WidgetSamples.data(emptyList(), age = Duration.ofDays(2))

        assertEquals("Updated 2d ago", WidgetSamples.face(data, SMALL).note)
        assertEquals("Updated 2d ago", WidgetSamples.face(data, MEDIUM).note)
    }

    @Test
    fun `a cache older than a day shows Updated 1d ago`() {
        val data = WidgetSamples.data(age = Duration.ofHours(30))

        assertEquals("Updated 1d ago", WidgetSamples.face(data, SMALL).note)
        assertEquals("Updated 1d ago", WidgetSamples.face(data, MEDIUM).note)
    }

    @Test
    fun `a stale medium gives its last row to the age`() {
        val face = WidgetSamples.face(WidgetSamples.data(age = Duration.ofHours(30)), MEDIUM)

        assertEquals(listOf("W2701", "W2702"), face.rows.map { row -> row.identifier })
    }

    @Test
    fun `a list exactly a day old shows no age`() {
        assertNull(WidgetSamples.data(age = Duration.ofDays(1)).age)
    }

    @Test
    fun `a list a second over a day old is stale`() {
        val age = Duration.ofDays(1).plusSeconds(1)

        assertEquals(age, WidgetSamples.data(age = age).age)
    }

    @Test
    fun `a list fetched in the future shows no age`() {
        assertNull(WidgetSamples.data(age = Duration.ofDays(-2)).age)
    }

    @Test
    fun `row taps carry the push keys`() {
        assertEquals(
            listOf(
                RouteKeys("review_requested", 2701, 7),
                RouteKeys("claim_expired", 2702, 7),
                RouteKeys("after_goal_failed", 509, 7)
            ),
            WidgetSamples.face(WidgetSamples.data(), MEDIUM).rows.map { row -> row.tap }
        )
    }

    @Test
    fun `a released row carries its push's kind`() {
        val data = WidgetSamples.data(listOf(WidgetSamples.RELEASED))

        assertEquals(RouteKeys("task_unclaimed", 2703, 8), data.rows.single().tap)
    }

    @Test
    fun `an empty Ready column, which sends no push, opens Now`() {
        val data = WidgetSamples.data(listOf(WidgetSamples.READY_EMPTY))

        assertEquals(DecisionsWidgetEntry.OPEN_NOW, data.rows.single().tap)
        assertNull(data.rows.single().identifier)
    }

    @Test
    fun `a row with no task opens Now`() {
        val data = WidgetSamples.data(listOf(WidgetSamples.REVIEW.copy(taskId = null)))

        assertEquals(DecisionsWidgetEntry.OPEN_NOW, data.rows.single().tap)
    }

    private fun message(text: String, layout: DecisionsWidgetLayout) =
        DecisionsWidgetFace(layout, "Waiting on you", note = text)

    private companion object {
        const val NOTHING = "Nothing is waiting on you. Your agents have what they need."
    }
}
