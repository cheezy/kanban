package com.stridelikeaboss.app.widget

import android.app.Application
import android.content.Intent
import android.view.LayoutInflater
import android.view.View
import android.widget.FrameLayout
import android.widget.ImageView
import androidx.compose.ui.unit.DpSize
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.push.RouteKeys
import com.stridelikeaboss.widget.R
import java.time.Duration
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.GraphicsMode

/** The widget as the launcher holds it: its texts, its taps, and the layout shown before the app has drawn it. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class DecisionsWidgetViewTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()

    @Test
    fun `small draws the count, its label and the counts by kind`() = runTest {
        assertEquals(
            listOf("5", "waiting on you", "1 review · 3 problems"),
            WidgetDrawing.texts(draw(size = WidgetSamples.SMALL))
        )
    }

    @Test
    fun `medium draws identifiers and kinds, and no other text`() = runTest {
        assertEquals(
            listOf(
                "Waiting on you",
                "5",
                "W2701",
                "Review · holds up 3",
                "W2702",
                "Claim expired · holds up 2",
                "G509",
                "Goal hook failed"
            ),
            WidgetDrawing.texts(draw(size = WidgetSamples.MEDIUM))
        )
    }

    @Test
    fun `a stale medium draws the age under its rows`() = runTest {
        val texts = WidgetDrawing.texts(draw(WidgetSamples.data(age = Duration.ofHours(30))))

        assertEquals("Updated 1d ago", texts.last())
    }

    @Test
    fun `an empty Ready column's row draws no identifier`() = runTest {
        val texts = WidgetDrawing.texts(draw(WidgetSamples.data(listOf(WidgetSamples.READY_EMPTY))))

        assertEquals(listOf("Waiting on you", "1", "Ready is empty"), texts)
    }

    @Test
    fun `a tap on a row's identifier opens the row's keys`() = runTest {
        assertEquals(RouteKeys("review_requested", 2701, 7), opened("W2701"))
    }

    @Test
    fun `a tap on a row's words opens the row's keys`() = runTest {
        assertEquals(RouteKeys("claim_expired", 2702, 7), opened("Claim expired · holds up 2"))
    }

    @Test
    fun `a tap on the last row opens its own keys`() = runTest {
        assertEquals(RouteKeys("after_goal_failed", 509, 7), opened("G509"))
    }

    @Test
    fun `a tap on the title opens Now`() = runTest {
        assertEquals(DecisionsWidgetEntry.OPEN_NOW, opened("Waiting on you"))
    }

    @Test
    fun `a tap on the small widget opens Now`() = runTest {
        assertEquals(DecisionsWidgetEntry.OPEN_NOW, opened("waiting on you", size = WidgetSamples.SMALL))
    }

    @Test
    fun `a tap on the sign-in entry opens the app`() = runTest {
        val text = "Sign in to see what is waiting on you."

        assertEquals(DecisionsWidgetEntry.OPEN_NOW, opened(text, DecisionsWidgetData.SignedOut))
    }

    @Test
    fun `TalkBack reads no picture`() = runTest {
        val pictures = WidgetDrawing.views(draw()).filterIsInstance<ImageView>()

        assertTrue("the logo and the dots are drawn", pictures.isNotEmpty())
        assertEquals(emptyList<CharSequence>(), pictures.mapNotNull { image -> image.contentDescription })
    }

    @Test
    fun `the layout before the first unlock holds the title alone`() {
        val first = LayoutInflater.from(app).inflate(R.layout.widget_title, FrameLayout(app))

        assertEquals(listOf("Waiting on you"), WidgetDrawing.texts(first))
    }

    private suspend fun draw(
        data: DecisionsWidgetData = WidgetSamples.data(),
        size: DpSize = WidgetSamples.MEDIUM
    ): View = WidgetDrawing.view(app, data, size)

    /** The keys of the intent a tap on [text] starts. */
    private suspend fun opened(
        text: String,
        data: DecisionsWidgetData = WidgetSamples.data(),
        size: DpSize = WidgetSamples.MEDIUM
    ): RouteKeys? {
        WidgetDrawing.tap(draw(data, size), text)
        val started: Intent? = shadowOf(app).nextStartedActivity
        return RouteKeys.of { name -> started?.getStringExtra(name) }
    }
}
