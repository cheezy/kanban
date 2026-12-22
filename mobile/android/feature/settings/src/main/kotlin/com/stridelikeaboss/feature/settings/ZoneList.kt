package com.stridelikeaboss.feature.settings

import android.icu.lang.UCharacter
import android.icu.text.Collator
import android.icu.text.Normalizer2
import android.icu.text.TimeZoneNames
import android.icu.util.TimeZone
import com.stridelikeaboss.feature.settings.notify.QuietHoursText
import java.util.Locale
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.withContext

/** A time zone the quiet hours can follow: its IANA [id], its [city] and its year-round [name] in the reader's language. */
internal data class ZoneChoice(val id: String, val city: String, val name: String)

/** The time zones Android knows, one for each place, and the search over them. */
internal class ZoneList(private val dispatcher: CoroutineDispatcher) {
    private class Named(val choice: ZoneChoice, val words: List<String>)

    private class Listing(val locale: Locale, val zones: List<Named>)

    @Volatile private var last: Listing? = null

    /** The zones whose city, name or id holds [query] in any case, width, kana or accent; all of them for a blank one. */
    suspend fun matching(query: String, locale: Locale): List<ZoneChoice> = withContext(dispatcher) {
        val wanted = folded(query.trim())
        listing(locale).filter { zone -> zone.words.any { word -> wanted in word } }.map { zone -> zone.choice }
    }

    private fun listing(locale: Locale): List<Named> {
        last?.let { kept -> if (kept.locale == locale) return kept.zones }
        val names = TimeZoneNames.getInstance(locale)
        val zones = TimeZone.getAvailableIDs(TimeZone.SystemTimeZoneType.CANONICAL_LOCATION, null, null)
            .map { id ->
                val city = names.getExemplarLocationName(id) ?: id.substringAfterLast('/').replace('_', ' ')
                ZoneChoice(id = id, city = city, name = QuietHoursText.zone(id, locale))
            }
            .sortedWith(compareBy(Collator.getInstance(locale)) { choice -> choice.city })
            .map { choice -> Named(choice, listOf(choice.city, choice.name, choice.id).map(::folded)) }
        last = Listing(locale, zones)
        return zones
    }

    internal companion object {
        /** Whether both ids name one zone: a phone says "Asia/Kolkata" where ICU's list says "Asia/Calcutta". */
        fun same(one: String, other: String): Boolean = canonical(one) == canonical(other)

        private fun canonical(id: String): String = TimeZone.getCanonicalID(id) ?: id

        /** [text] as the search compares it: katakana for hiragana, and no accents, but a kana keeps its voicing mark. */
        fun folded(text: String): String {
            val bare = Normalizer2.getNFKDInstance().normalize(text)
                .filterNot { char -> char.category == CharCategory.NON_SPACING_MARK && char !in VOICING_MARKS }
                .map { char -> if (char in HIRAGANA) char + KANA_APART else char }
                .joinToString("")
                .replace('_', ' ')
            return UCharacter.foldCase(Normalizer2.getNFKCInstance().normalize(bare), true)
        }

        private const val VOICING_MARKS = "\u3099\u309A"
        private val HIRAGANA = '\u3041'..'\u3096'
        private const val KANA_APART = 0x60
    }
}
