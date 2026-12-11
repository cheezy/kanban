package com.stridelikeaboss.feature.now

/** Whether a reply shows anything, by the server's rule, which refuses one of only blank or invisible characters. */
internal object VisibleText {
    private val BLANK_LETTERS = setOf(0x034F, 0x115F, 0x1160, 0x17B4, 0x17B5, 0x3164, 0xFFA0)
    private val VARIATION_SELECTORS = listOf(0x180B..0x180F, 0xFE00..0xFE0F, 0xE0100..0xE01EF)
    private val CONTROL_SPACES = (0x09..0x0D) + 0x85

    fun shows(text: String): Boolean = text.codePoints().anyMatch(::isVisible)

    private fun isVisible(codePoint: Int): Boolean = !Character.isSpaceChar(codePoint) &&
        codePoint !in CONTROL_SPACES &&
        Character.getType(codePoint) != Character.FORMAT.toInt() &&
        codePoint !in BLANK_LETTERS &&
        VARIATION_SELECTORS.none { range -> codePoint in range }
}
