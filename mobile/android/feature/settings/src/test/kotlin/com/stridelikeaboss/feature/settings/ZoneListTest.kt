package com.stridelikeaboss.feature.settings

import androidx.test.ext.junit.runners.AndroidJUnit4
import java.time.ZoneId
import java.util.Locale
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** The time zone list and its search, in the languages whose writing makes a search hard. */
@RunWith(AndroidJUnit4::class)
class ZoneListTest {
    @Test
    fun `a blank search lists every place once`() = runTest {
        val zones = found("  ", Locale.UK)

        assertTrue("only ${zones.size} zones", zones.size > 300)
        assertEquals(zones.size, zones.map { zone -> zone.id }.distinct().size)
    }

    @Test
    fun `every zone is one Java knows by the same id`() = runTest {
        val known = ZoneId.getAvailableZoneIds()

        assertEquals(emptyList<String>(), found("", Locale.UK).map { zone -> zone.id }.filterNot { id -> id in known })
    }

    @Test
    fun `a search finds a city by a part of its name in any case`() = runTest {
        assertEquals(listOf("Europe/London"), ids("LOND", Locale.UK))
    }

    @Test
    fun `a search finds a zone by its name`() = runTest {
        assertTrue("Europe/London" in ids("united kingdom", Locale.UK))
    }

    @Test
    fun `a search finds a zone by its id written with spaces`() = runTest {
        assertEquals(listOf("America/New_York"), ids("america/new york", Locale.UK))
    }

    @Test
    fun `a search finds a city written without its accents`() = runTest {
        assertEquals(listOf("Europe/Athens"), ids("athenes", Locale.FRANCE))
    }

    @Test
    fun `a search with an accent finds the same city`() = runTest {
        assertEquals(listOf("Europe/Athens"), ids("Athènes", Locale.FRANCE))
    }

    @Test
    fun `a search in Japanese finds a city in kanji`() = runTest {
        assertEquals(listOf("Asia/Tokyo"), ids("東京", Locale.JAPAN))
    }

    @Test
    fun `a search in Japanese finds a katakana city typed in hiragana`() = runTest {
        assertEquals(listOf("Europe/London"), ids("ろんどん", Locale.JAPAN))
    }

    @Test
    fun `a search in Japanese finds a city typed in half-width katakana`() = runTest {
        assertEquals(listOf("Europe/London"), ids("ﾛﾝﾄﾞﾝ", Locale.JAPAN))
    }

    @Test
    fun `a search in Japanese finds a city by its id in Latin letters`() = runTest {
        assertEquals(listOf("Asia/Tokyo"), ids("tokyo", Locale.JAPAN))
    }

    @Test
    fun `a search in Japanese finds a city typed in full-width letters`() = runTest {
        assertEquals(listOf("Asia/Tokyo"), ids("ＴＯＫＹＯ", Locale.JAPAN))
    }

    @Test
    fun `a Japanese voicing mark is part of the letter and no accent`() {
        assertFalse(ZoneList.folded("ハリ") == ZoneList.folded("バリ"))
        assertFalse(ZoneList.folded("ハリ") == ZoneList.folded("パリ"))
    }

    @Test
    fun `a search that matches nothing finds nothing`() = runTest {
        assertEquals(emptyList<String>(), ids("Olympus Mons", Locale.UK))
    }

    @Test
    fun `cities are in the order the language sorts them`() = runTest {
        val cities = found("", Locale.GERMANY).map { zone -> zone.city }

        assertEquals(listOf("Ürümqi", "Wien"), cities.filter { city -> city == "Wien" || city == "Ürümqi" })
    }

    @Test
    fun `a zone's words follow the language asked for`() = runTest {
        val zones = zoneList()
        zones.matching("", Locale.UK)

        val german = zones.matching("Vereinigtes", Locale.GERMANY).single { zone -> zone.id == "Europe/London" }

        assertEquals("Vereinigtes Königreich (Ortszeit)", german.name)
    }

    @Test
    fun `an older name of a zone is the same zone`() {
        assertTrue(ZoneList.same("Asia/Kolkata", "Asia/Calcutta"))
        assertFalse(ZoneList.same("Asia/Kolkata", "Asia/Colombo"))
    }

    @Test
    fun `a zone Android does not know is itself alone`() {
        assertTrue(ZoneList.same("Mars/Olympus_Mons", "Mars/Olympus_Mons"))
        assertFalse(ZoneList.same("Mars/Olympus_Mons", "Mars/Gale"))
    }

    private fun TestScope.zoneList() = ZoneList(StandardTestDispatcher(testScheduler))

    private suspend fun TestScope.found(query: String, locale: Locale): List<ZoneChoice> =
        zoneList().matching(query, locale)

    private suspend fun TestScope.ids(query: String, locale: Locale): List<String> =
        found(query, locale).map { zone -> zone.id }
}
