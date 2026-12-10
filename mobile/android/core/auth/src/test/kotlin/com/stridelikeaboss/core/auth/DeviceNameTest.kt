package com.stridelikeaboss.core.auth

import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith

// On Robolectric for Android's ICU, which finds where one character ends.
@RunWith(AndroidJUnit4::class)
class DeviceNameTest {
    private fun details(name: String?, model: String? = "Pixel 7") =
        DeviceDetails.of(name = name, deviceClass = DeviceClass.PHONE, model = model)

    @Test
    fun `cuts to 255 code points and strips invisible format characters`() {
        // Each rocket is one code point and two UTF-16 units.
        val name =
            DIRECTION_OVERRIDE + "Ada" + ZERO_WIDTH_SPACE + "'s " + BYTE_ORDER_MARK + "phone " + ROCKET.repeat(300)

        val shown = details(name).name

        assertEquals("Ada's phone " + ROCKET.repeat(243), shown)
        assertEquals(255, shown.codePointCount(0, shown.length))
    }

    @Test
    fun `strips control characters and line separators and trims the ends`() {
        val name =
            "  " + TAB + "Ada" + NUL + "s" + LINE_SEPARATOR + "pho" + PARAGRAPH_SEPARATOR + "ne" + LINE_FEED + " "

        assertEquals("Adasphone", details(name).name)
    }

    @Test
    fun `keeps the joiners and tags emoji are written with`() {
        assertEquals("$FAMILY $SCOTLAND", details("$FAMILY $SCOTLAND").name)
    }

    @Test
    fun `never cuts inside a character`() {
        // 254 letters, then a family of five code points joined into one character.
        val shown = details("a".repeat(254) + FAMILY).name

        assertEquals("a".repeat(254), shown)
    }

    @Test
    fun `a name with nothing visible is sent as the model name`() {
        assertEquals("Pixel 7", details("$ZERO_WIDTH_SPACE $HANGUL_FILLER$SOFT_HYPHEN").name)
    }

    @Test
    fun `an empty name is sent as the model name`() {
        assertEquals("Pixel 7", details("").name)
    }

    @Test
    fun `a device with no name is sent as the model name`() {
        assertEquals("Pixel 7", details(null).name)
    }

    @Test
    fun `a model with nothing visible either is sent as the product's name`() {
        assertEquals("Android", details(ZERO_WIDTH_SPACE, model = " $LEFT_TO_RIGHT_MARK").name)
    }

    @Test
    fun `a device with no name and no model is sent as the product's name`() {
        assertEquals("Android", details(null, model = null).name)
    }

    @Test
    fun `a name of joiners alone shows nothing`() {
        assertNull(DeviceName.shown(JOINER + NON_JOINER))
    }

    @Test
    fun `every other field is cut to 255 code points`() {
        val long = "x".repeat(300)
        val cut = "x".repeat(255)

        val details = DeviceDetails.of(
            name = "Pixel",
            deviceClass = DeviceClass.TABLET,
            model = long,
            osVersion = long,
            appVersion = long,
            locale = long,
            timeZone = long
        )

        assertEquals(listOf(cut, cut, cut, cut, cut), fields(details))
    }

    @Test
    fun `a short field is sent as it is, and the authorize page gets the name and class`() {
        val details = DeviceDetails.of(
            name = "Pixel",
            deviceClass = DeviceClass.TABLET,
            model = "Pixel 7",
            osVersion = "17",
            appVersion = "0.1.0",
            locale = "fr-CA",
            timeZone = "Europe/Paris"
        )

        assertEquals(listOf("Pixel 7", "17", "0.1.0", "fr-CA", "Europe/Paris"), fields(details))
        assertEquals(DeviceClass.TABLET, details.deviceClass)
        assertEquals(AuthorizeDevice("Pixel", DeviceClass.TABLET), details.authorize)
    }

    @Test
    fun `keeps the non-joiner Persian words are written with`() {
        val word = text(0x0645, 0x06CC) + NON_JOINER + text(0x062E, 0x0648, 0x0627, 0x0647, 0x0645)

        assertEquals(word, details(word).name)
    }

    @Test
    fun `strips half of a surrogate pair left alone`() {
        assertEquals("Pixel", details("Pix" + LONE_SURROGATE + "el").name)
    }

    @Test
    fun `blank letters around a no-break space show nothing`() {
        assertNull(DeviceName.shown(HANGUL_FILLER + NO_BREAK_SPACE + HANGUL_FILLER))
    }

    @Test
    fun `a name of emoji variation selectors alone is sent as the model name`() {
        assertEquals("Pixel 7", details(text(0xFE00, 0xFE0F)).name)
    }

    @Test
    fun `a name of Mongolian variation selectors alone is sent as the model name`() {
        assertEquals("Pixel 7", details(text(0x180B, 0x180F)).name)
    }

    @Test
    fun `a name of supplementary variation selectors alone is sent as the model name`() {
        assertEquals("Pixel 7", details(text(0xE0100, 0xE01EF)).name)
    }

    @Test
    fun `a heart keeps the variation selector that colours it`() {
        val heart = text(0x2764, 0xFE0F)

        assertEquals(heart, details(heart).name)
    }

    private fun fields(details: DeviceDetails): List<String?> =
        with(details) { listOf(model, osVersion, appVersion, locale, timeZone) }

    // Written as code points: an invisible character typed into a source file cannot be reviewed.
    private companion object {
        fun text(vararg codePoints: Int): String = String(codePoints, 0, codePoints.size)

        val NUL = text(0x0000)
        val TAB = text(0x0009)
        val LINE_FEED = text(0x000A)
        val NO_BREAK_SPACE = text(0x00A0)
        val SOFT_HYPHEN = text(0x00AD)
        val ZERO_WIDTH_SPACE = text(0x200B)
        val NON_JOINER = text(0x200C)
        val JOINER = text(0x200D)
        val LEFT_TO_RIGHT_MARK = text(0x200E)
        val LINE_SEPARATOR = text(0x2028)
        val PARAGRAPH_SEPARATOR = text(0x2029)
        val DIRECTION_OVERRIDE = text(0x202E)
        val HANGUL_FILLER = text(0x3164)
        val LONE_SURROGATE = text(0xD83D)
        val BYTE_ORDER_MARK = text(0xFEFF)
        val ROCKET = text(0x1F680)

        /** Man, woman, girl joined by zero-width joiners: five code points, one character. */
        val FAMILY = text(0x1F468, 0x200D, 0x1F469, 0x200D, 0x1F467)

        /** The flag of Scotland: a black flag, five tag letters and the tag that ends them. */
        val SCOTLAND = text(0x1F3F4, 0xE0067, 0xE0062, 0xE0073, 0xE0063, 0xE0074, 0xE007F)
    }
}
