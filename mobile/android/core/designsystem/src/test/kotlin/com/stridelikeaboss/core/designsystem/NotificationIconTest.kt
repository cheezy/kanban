package com.stridelikeaboss.core.designsystem

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.GraphicsMode

/** The notification's small icon, which Android draws from its alpha alone: a tile there would be a solid square. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class NotificationIconTest {
    private val icon = draw()

    @Test
    fun `the icon is a mark on a clear ground`() {
        val drawn = pixels().count { pixel -> Color.alpha(pixel) > 0 }.toFloat() / (SIZE * SIZE)

        assertTrue("$drawn of the icon is drawn", drawn in 0.15f..0.5f)
    }

    @Test
    fun `the mark keeps clear of the icon's edge`() {
        val edge = (0 until SIZE).flatMap { at ->
            listOf(icon.getPixel(at, 0), icon.getPixel(at, SIZE - 1), icon.getPixel(0, at), icon.getPixel(SIZE - 1, at))
        }

        assertEquals(emptyList<Int>(), edge.filter { pixel -> Color.alpha(pixel) > 0 })
    }

    @Test
    fun `the mark is one colour`() {
        val colours = pixels().filter { pixel -> Color.alpha(pixel) == 255 }.toSet()

        assertEquals(setOf(Color.WHITE), colours)
    }

    private fun pixels() = IntArray(SIZE * SIZE).also { all -> icon.getPixels(all, 0, SIZE, 0, 0, SIZE, SIZE) }.toList()

    private fun draw(): Bitmap {
        val drawable = ApplicationProvider.getApplicationContext<Context>().getDrawable(R.drawable.ic_notification)!!
        return Bitmap.createBitmap(SIZE, SIZE, Bitmap.Config.ARGB_8888).also { bitmap ->
            drawable.setBounds(0, 0, SIZE, SIZE)
            drawable.draw(Canvas(bitmap))
        }
    }

    private companion object {
        /** 24 dp on a phone of 640 dpi. */
        const val SIZE = 96
    }
}
