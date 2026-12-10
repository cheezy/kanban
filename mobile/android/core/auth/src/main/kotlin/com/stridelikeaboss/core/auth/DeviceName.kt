package com.stridelikeaboss.core.auth

import android.icu.text.BreakIterator
import java.util.Locale

/**
 * The device name and the other device fields as the server takes them, by
 * the iOS app's rule (`DeviceDetails.swift`). The server refuses a name with
 * control or direction characters, a name with nothing that shows, and any
 * field longer than [LIMIT] code points.
 */
internal object DeviceName {
    const val LIMIT = 255

    /** The zero-width non-joiner and joiner, which join emoji and shape Arabic and Indic scripts. */
    private val JOINERS = setOf(0x200C, 0x200D)

    /** The tag characters of subdivision flags, such as Scotland's. */
    private val TAGS = 0xE0020..0xE007F

    /** Letters that draw nothing, which the server counts as not showing. */
    private val BLANK_LETTERS = setOf(0x034F, 0x115F, 0x1160, 0x17B4, 0x17B5, 0x3164, 0xFFA0)

    /**
     * The variation selectors, Mongolian's first: marks that only choose how
     * the character before them is drawn, which the server counts as not
     * showing either (`Kanban.ChangesetText`).
     */
    private val VARIATION_SELECTORS = listOf(0x180B..0x180F, 0xFE00..0xFE0F, 0xE0100..0xE01EF)

    /**
     * [name] without its control, direction and other invisible format
     * characters, trimmed and cut to [LIMIT]; null when nothing of it shows.
     */
    fun shown(name: String): String? {
        val kept = StringBuilder()
        name.codePoints().filter(::isKept).forEach(kept::appendCodePoint)
        return limited(kept.toString().trim()).takeIf { text -> text.codePoints().anyMatch(::isVisible) }
    }

    /**
     * [value] cut to at most [LIMIT] code points. The cut keeps whole
     * characters, so an accent or an emoji is never split from the rest of
     * its character.
     */
    fun limited(value: String): String {
        if (value.codePointCount(0, value.length) <= LIMIT) return value
        val characters = BreakIterator.getCharacterInstance(Locale.ROOT)
        characters.setText(value)
        var end = 0
        var codePoints = 0
        var next = characters.next()
        while (next != BreakIterator.DONE) {
            codePoints += value.codePointCount(end, next)
            if (codePoints > LIMIT) break
            end = next
            next = characters.next()
        }
        return value.substring(0, end)
    }

    private fun isKept(codePoint: Int): Boolean = when (Character.getType(codePoint).toByte()) {
        Character.CONTROL, Character.LINE_SEPARATOR, Character.PARAGRAPH_SEPARATOR, Character.SURROGATE -> false
        Character.FORMAT -> codePoint in JOINERS || codePoint in TAGS
        else -> true
    }

    // White space that is no space character is a control character, which isKept has taken out.
    private fun isVisible(codePoint: Int): Boolean = !Character.isSpaceChar(codePoint) &&
        Character.getType(codePoint).toByte() != Character.FORMAT &&
        codePoint !in BLANK_LETTERS &&
        VARIATION_SELECTORS.none { codePoint in it }
}
