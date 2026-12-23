package com.stridelikeaboss.core.designsystem.testing

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.Hyphens
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.wrapping
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** What the emulator's accessibility audit counts as a clipped text and as a word broken with no hyphen. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "de-w411dp-h914dp-xxhdpi")
class TextCutsTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun `a text taller than its box is cut`() {
        compose.setContent { StrideTheme { Box(Modifier.width(120.dp).height(20.dp)) { Text(SENTENCE) } } }

        assertEquals(listOf(SENTENCE), compose.cutTexts())
    }

    @Test
    fun `a text ended with an ellipsis is cut`() {
        compose.setContent {
            StrideTheme {
                Box(Modifier.width(120.dp)) { Text(SENTENCE, maxLines = 2, overflow = TextOverflow.Ellipsis) }
            }
        }

        assertEquals(listOf(SENTENCE), compose.cutTexts())
    }

    @Test
    fun `a file's path ended with an ellipsis is no cut text`() {
        compose.setContent {
            StrideTheme {
                Box(Modifier.width(120.dp)) {
                    Text("lib/kanban/tasks/dependencies.ex", maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }

        assertEquals(emptyList<String>(), compose.cutTexts())
    }

    @Test
    fun `a text with more lines than it may draw is cut`() {
        compose.setContent {
            StrideTheme { Box(Modifier.width(120.dp)) { Text(SENTENCE, maxLines = 2, overflow = TextOverflow.Clip) } }
        }

        assertEquals(listOf(SENTENCE), compose.cutTexts())
    }

    @Test
    fun `a text that wraps in a box as tall as it is whole`() {
        compose.setContent { StrideTheme { Box(Modifier.width(120.dp)) { Text(SENTENCE) } } }

        assertEquals(emptyList<String>(), compose.cutTexts())
    }

    @Test
    fun `a field that scrolls its text is no cut text`() {
        compose.setContent {
            StrideTheme { BasicTextField(SENTENCE, onValueChange = {}, Modifier.width(120.dp).height(20.dp)) }
        }

        assertEquals(emptyList<String>(), compose.cutTexts())
    }

    @Test
    fun `a long word that breaks with a hyphen is whole`() {
        showWord(NARROW) { style -> style.wrapping() }

        assertEquals(emptyList<String>(), compose.brokenWords())
    }

    @Test
    fun `a long word that breaks with no hyphen is named by its halves`() {
        // Android hyphenates no word this short, so it breaks where the line ends.
        showWord(NARROWEST, "Boards") { style -> style.wrapping() }

        assertEquals(setOf("Boards"), compose.brokenWords().map { halves -> halves.replace("|", "") }.toSet())
    }

    @Test
    fun `a word broken between two kerned letters is named, not taken for a hyphen`() {
        // A simple line break fills the first line, so the word breaks after the kerned pair.
        showWord(KERNED, "Wertung") { style -> style.copy(hyphens = Hyphens.Auto) }

        assertEquals(listOf("Wert|ung"), compose.brokenWords())
    }

    @Test
    fun `code that breaks anywhere breaks no word`() {
        showWord(NARROW) { StrideTextStyles.code }

        assertEquals(emptyList<String>(), compose.brokenWords())
    }

    @Test
    fun `a long word whose style asks for no hyphens is named`() {
        showWord(NARROW) { style -> style }

        assertEquals(setOf(WORD), compose.brokenWords().map { halves -> halves.replace("|", "") }.toSet())
    }

    @Test
    fun `a name in one word that breaks is no broken word`() {
        showWord(NARROWEST, "SignIn") { style -> style.wrapping() }

        assertEquals(emptyList<String>(), compose.brokenWords())
    }

    @Test
    fun `a file's path that breaks is no broken word`() {
        showWord(NARROWEST, "lib/boards.ex") { style -> style.wrapping() }

        assertEquals(emptyList<String>(), compose.brokenWords())
    }

    @Test
    fun `a word before a full stop that breaks is named`() {
        showWord(NARROWEST, "Boards.") { style -> style.wrapping() }

        assertEquals(setOf("Boards"), compose.brokenWords().map { halves -> halves.replace("|", "") }.toSet())
    }

    @Test
    fun `Japanese that breaks between two letters breaks no word`() {
        showWord(NARROWEST, "カスタム通知の設定") { style -> style.wrapping() }

        assertEquals(emptyList<String>(), compose.brokenWords())
    }

    @Test
    fun `a short text in a wide box is whole`() {
        showWord(WIDE, "Jetzt") { style -> style.wrapping() }

        assertEquals(emptyList<String>(), compose.cutTexts())
    }

    @Test
    fun `a word wider than a line that does not wrap is cut`() {
        compose.setContent {
            StrideTheme {
                Box(Modifier.width(NARROW)) { Text(AnnotatedString(SENTENCE), maxLines = 1, softWrap = false) }
            }
        }

        assertEquals(listOf(SENTENCE), compose.cutTexts())
    }

    @Test
    fun `a line that breaks between two words breaks none`() {
        showWord(ONE_WORD, "warten darauf") { style -> style.wrapping() }

        assertEquals(emptyList<String>(), compose.brokenWords())
    }

    private fun showWord(width: Dp, word: String = WORD, change: (TextStyle) -> TextStyle) {
        compose.setContent {
            StrideTheme {
                Box(Modifier.width(width)) { Text(word, style = change(MaterialTheme.typography.titleLarge)) }
            }
        }
    }

    private companion object {
        const val SENTENCE = "Die Prüfung wartet auf eine Entscheidung der verantwortlichen Person"
        const val WORD = "Benachrichtigungseinstellungen"
        val NARROWEST = 40.dp

        /** Holds "Wert", whose r and t are kerned, and not "Wer-". */
        val KERNED = 49.dp
        val ONE_WORD = 90.dp
        val NARROW = 160.dp
        val WIDE = 400.dp
    }
}
