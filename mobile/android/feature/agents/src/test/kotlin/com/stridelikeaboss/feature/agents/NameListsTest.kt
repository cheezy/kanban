package com.stridelikeaboss.feature.agents

import androidx.test.ext.junit.runners.AndroidJUnit4
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class NameListsTest {
    @Test
    fun `one name stands alone`() {
        assertEquals("Claude", format(Locale.US, "Claude"))
    }

    @Test
    fun `two names join with and`() {
        assertEquals("Claude and Codex", format(Locale.US, "Claude", "Codex"))
    }

    @Test
    fun `three names join as the reader's language joins them`() {
        assertEquals("Claude, Codex und Cursor", format(Locale.GERMANY, "Claude", "Codex", "Cursor"))
    }

    private fun format(locale: Locale, vararg names: String): String =
        NameLists.format(NameList(names.toList()), locale)
}
