package com.stridelikeaboss.feature.now

import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

@RunWith(Parameterized::class)
class VisibleTextTest(private val name: String, private val text: String, private val shows: Boolean) {
    @Test
    fun `a reply shows only what the server counts as visible`() {
        assertEquals(name, shows, VisibleText.shows(text))
    }

    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun cases(): List<Array<Any>> = listOf(
            arrayOf("empty", "", false),
            arrayOf("spaces and a tab", " \t\n ", false),
            arrayOf("line tabulation", "\u000B", false),
            arrayOf("form feed", "\u000C", false),
            arrayOf("carriage return", "\r", false),
            arrayOf("next line", "\u0085", false),
            arrayOf("no-break space", "\u00A0", false),
            arrayOf("zero width space", "\u200B", false),
            arrayOf("byte order mark", "\uFEFF", false),
            arrayOf("hangul choseong filler", "\u115F", false),
            arrayOf("hangul jungseong filler", "\u1160", false),
            arrayOf("khmer vowel inherent aq", "\u17B4", false),
            arrayOf("khmer vowel inherent aa", "\u17B5", false),
            arrayOf("hangul filler", "\u3164", false),
            arrayOf("halfwidth hangul filler", "\uFFA0", false),
            arrayOf("combining grapheme joiner", "\u034F", false),
            arrayOf("first variation selector", "\uFE00", false),
            arrayOf("variation selector alone", "\uFE0F", false),
            arrayOf("supplementary variation selector", "\uDB40\uDD00", false),
            arrayOf("last supplementary variation selector", "\uDB40\uDDEF", false),
            arrayOf("mongolian selector", "\u180B", false),
            arrayOf("last mongolian selector", "\u180F", false),
            arrayOf("a letter", "a", true),
            arrayOf("a letter among invisible ones", "\u200B a \u200B", true),
            arrayOf("braille blank", "\u2800", true),
            arrayOf("combining accent", "\u0301", true),
            arrayOf("flag emoji", "\uD83C\uDDEF\uD83C\uDDF5", true),
            arrayOf("japanese", "返信", true)
        )
    }
}
